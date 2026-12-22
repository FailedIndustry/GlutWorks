local datanet = ix.datanet

-- Readers: Combine locks and forcefields read the cards a player carries, with no PIN, never their uniform. Each has
-- a requirement (a scope) and a fallback for when its source answers nothing, chosen per node:
--   CLOSED     no one passes
--   SIGNATURE  any card that checks out passes, revoked or not (the device can't ask)
--   OPEN       everyone passes
-- A lock or field no authority has claimed pairs with the first good card shown to it and joins its realm.

datanet.FALLBACK_CLOSED = "closed"
datanet.FALLBACK_SIGNATURE = "signature"
datanet.FALLBACK_OPEN = "open"

datanet.fallbackNames = {closed = "CLOSED", signature = "SIGNATURE", open = "OPEN"}
datanet.fallbackOrder = {"signature", "closed", "open"}

-- What a lock may ask for, in the order THIS NODE cycles them.
datanet.lockNeeds = {"door.secure", "door.public", "door.restricted"}

--- A device's fallback setting.
function datanet.Fallback(entity)
	return datanet.Setting(entity, "fallback", datanet.FALLBACK_SIGNATURE)
end

--- Reads the cards a player carries at a reader that needs `required`. Returns whether they pass, and how:
--- "card" (a card checked with what the device knows), "signature" (a card that checks out, with nothing to say
--- whether it was revoked since), "open" (the fallback lets everyone through), or why not: "nocard", "low", "dead"
--- (a revoked or forged card that would have passed), "nosource" (fallback CLOSED and nothing answers). The card
--- read is returned third. With `bConfigure` the OPEN fallback lets nobody change the device.
function datanet.ReaderCheck(entity, client, required, bConfigure)
	local fallback = datanet.Fallback(entity)
	local cards = datanet.CardsCarried(client)
	local trusted, dead, best

	-- a reader nobody claimed takes the realm of the first card it's shown that checks out under its own root and
	-- grants what the reader asks (so papers in the same pocket don't hand a fitted lock to the regime)
	if (datanet.DeviceRealm(entity) == "") then
		for _, held in ipairs(cards) do
			local cert = held.card and held.card.cert
			local bGood = cert and cert.realm and datanet.GetKey(cert.realm) and datanet.CheckCard(held.card, {
				secretOf = function(kid) local key = datanet.GetKey(kid) return key and key.secret end,
				trusted = {[cert.realm] = true}, now = os.time(), required = required,
			})

			if (bGood) then
				datanet.Claim(entity, cert.realm)
				datanet.Audit(entity, {name = cert.sub and cert.sub.name or "", card = cert.serial}, "paired",
					"PAIRED WITH " .. datanet.RealmName(cert.realm) .. " BY CARD " .. cert.serial)
				break
			end
		end
	end

	for _, held in ipairs(cards) do
		if (held.card) then
			local ok, reason, info = datanet.CheckAt(entity, held.card, required)

			if (ok and !info.revocationUnknown) then
				trusted = held
				break
			elseif (ok) then
				best = best or held
			elseif (reason == "revoked" or reason == "forged" or reason == "unrecorded") then
				-- would it have passed, but for that?
				if (datanet.HasScope(held.card.cert.scopes, required)) then
					dead = dead or {held = held, reason = reason}
				end
			end
		end
	end

	if (trusted) then
		return true, "card", trusted
	end

	if (best) then
		if (fallback == datanet.FALLBACK_CLOSED) then
			return false, "nosource", best
		end

		return true, "signature", best
	end

	if (dead) then
		local cert = dead.held.card.cert

		-- a field asks twice a second while someone leans on it: the same dead card is reported once a minute
		entity.ixDnetDeadSeen = entity.ixDnetDeadSeen or {}

		if ((entity.ixDnetDeadSeen[cert.serial] or 0) < CurTime()) then
			entity.ixDnetDeadSeen[cert.serial] = CurTime() + 60

			datanet.Audit(entity, {name = cert.sub and cert.sub.name or "", card = cert.serial}, "dead card",
				string.upper(dead.reason) .. " CARD " .. datanet.DescribeCard(dead.held.card) .. " SHOWN", true)
		end

		return false, "dead", dead.held
	end

	if (fallback == datanet.FALLBACK_OPEN and !bConfigure and !datanet.View(entity, "revocations")) then
		return true, "open"
	end

	for _, held in ipairs(cards) do
		if (held.card) then
			return false, "low", held
		end
	end

	return false, "nocard"
end

--- Who a reader logs a card as.
function datanet.CardBy(held)
	local cert = held and held.card and held.card.cert

	return cert and {name = cert.sub and cert.sub.name or "", card = cert.serial or ""} or {name = "", card = ""}
end

-- ------------------------------------------------------------------ locks

--- What a lock asks for.
function datanet.LockNeed(lock)
	return datanet.Setting(lock, "need", datanet.lockNeeds[1])
end

--- A player works a lock: it opens or shuts for a card that grants what it asks. Returns whether it did.
function datanet.UseLock(lock, client)
	if (!lock.dnet) then
		return false
	end

	local ok, how, held = datanet.ReaderCheck(lock, client, datanet.LockNeed(lock))

	if (!ok) then
		return false, how
	end

	lock:SetLocked(!lock:GetLocked())

	local action = lock:GetLocked() and "door locked" or "door unlocked"

	datanet.Audit(lock, datanet.CardBy(held), action, string.upper(action) .. (how == "card" and "" or
		(" (" .. datanet.fallbackNames[how == "open" and "open" or "signature"] .. ")")))

	return true, how
end

-- ------------------------------------------------------------------ forcefields

-- What each mode lets through: nil lets everyone pass.
datanet.fieldModes = {
	{name = "Off.", need = nil},
	{name = "Only allow a live card.", need = "field.citizen"},
	{name = "Only allow unit cards.", need = "field.units"},
}

--- Whether a player passes a forcefield, as last worked out: read by the collision check, which must answer at once
--- and the same way every time. Nothing is asked of the cards there; FieldTick works it out.
function datanet.FieldPasses(field, client)
	local mode = datanet.fieldModes[field:GetMode()] or datanet.fieldModes[1]

	if (!mode.need) then
		return true
	end

	return field.ixDnetPass != nil and field.ixDnetPass[client] == true
end

-- How near a player must be for a field to read their cards: the whole of its shield (up to 480 units from the post).
datanet.fieldReadRange = 640

--- Works out who passes each forcefield from the cards they carry, twice a second, for the players near it. A
--- change is told to that player's client (local var `dnetPass`, the entity indices of the fields they pass) and
--- the engine is told the collision rules changed, here and never inside the collision check.
function datanet.FieldTick()
	for _, field in ipairs(ents.FindByClass("ix_forcefield")) do
		local mode = field.dnet and datanet.fieldModes[field:GetMode()]

		if (mode and mode.need) then
			field.ixDnetPass = field.ixDnetPass or {}

			for _, client in ipairs(player.GetAll()) do
				local bNear = client:GetPos():DistToSqr(field:GetPos()) < datanet.fieldReadRange ^ 2
				local ok = bNear and client:GetCharacter() != nil and datanet.ReaderCheck(field, client, mode.need) or false

				if ((field.ixDnetPass[client] == true) != ok) then
					field.ixDnetPass[client] = ok or nil

					local passes = table.Copy(client:GetLocalVar("dnetPass", {}))

					passes[field:EntIndex()] = ok or nil
					client:SetLocalVar("dnetPass", passes)
					field:CollisionRulesChanged()
				end
			end
		end
	end
end

timer.Create("ixDatanetFields", 0.5, 0, function()
	datanet.FieldTick()
end)

--- A player works a forcefield's post: a card granting field.configure cycles its mode. Returns whether it did.
function datanet.UseField(field, client)
	local ok, how, held = datanet.ReaderCheck(field, client, "field.configure", true)

	if (!ok) then
		return false, how
	end

	local mode = field:GetMode() + 1

	if (mode > #datanet.fieldModes) then
		mode = 1
	end

	field:SetMode(mode)
	datanet.FieldTick()

	datanet.Audit(field, datanet.CardBy(held), "field set", "SET TO " .. string.upper(datanet.fieldModes[mode].name))

	return true, how, mode
end


