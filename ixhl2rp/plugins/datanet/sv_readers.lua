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

	-- a reader nobody claimed takes the realm of the first good card it's shown
	if (datanet.DeviceRealm(entity) == "") then
		for _, held in ipairs(cards) do
			local cert = held.card and held.card.cert

			if (cert and cert.realm and datanet.GetKey(cert.realm)) then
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

--- Whether a player passes a forcefield now: read every half second, and told to their client (local var
--- `dnetPass`, the entity indices of the fields they pass) so it predicts the same collision.
function datanet.FieldPasses(field, client)
	local mode = datanet.fieldModes[field:GetMode()] or datanet.fieldModes[1]

	if (!mode.need) then
		return true
	end

	client.ixDnetPass = client.ixDnetPass or {}

	local cached = client.ixDnetPass[field]

	if (cached and cached.expires > CurTime()) then
		return cached.pass
	end

	local ok = datanet.ReaderCheck(field, client, mode.need)

	client.ixDnetPass[field] = {pass = ok, expires = CurTime() + 0.5}

	local passes = client:GetLocalVar("dnetPass", {})

	if ((passes[field:EntIndex()] == true) != ok) then
		passes = table.Copy(passes)
		passes[field:EntIndex()] = ok or nil
		client:SetLocalVar("dnetPass", passes)
		field:CollisionRulesChanged()
	end

	return ok
end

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

	for _, other in ipairs(player.GetAll()) do
		if (other.ixDnetPass) then
			other.ixDnetPass[field] = nil
		end
	end

	datanet.Audit(field, datanet.CardBy(held), "field set", "SET TO " .. string.upper(datanet.fieldModes[mode].name))

	return true, how, mode
end

-- A reader's pass cache forgets a field when the network under it changes.
hook.Add("DatanetTopologyChanged", "ixDatanetReaders", function()
	for _, client in ipairs(player.GetAll()) do
		client.ixDnetPass = nil
	end
end)

hook.Add("DatanetSlotChanged", "ixDatanetReaders", function()
	for _, client in ipairs(player.GetAll()) do
		client.ixDnetPass = nil
	end
end)
