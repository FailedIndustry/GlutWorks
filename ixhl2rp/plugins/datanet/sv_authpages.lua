local datanet = ix.datanet

-- The console's authority pages: PERSONNEL (issue a card, revoke one, free a held one), KEYS (the keys a device
-- holds or a stick carries: copy, install, make a new issuing key, revoke one, print a card with one), TRUST (the
-- roots a device trusts), CLAIM NODES (bring a segment's unclaimed devices into the session's realm), FOUND
-- AUTHORITY (a realm of your own, on a terminal nobody claimed) and what THIS NODE adds for readers (fallback, what a
-- lock asks for, the record of issue).
local NORMAL, BRIGHT, DIM = datanet.STYLE_NORMAL, datanet.STYLE_BRIGHT, datanet.STYLE_DIM
local ALERT = datanet.STYLE_ALERT
local KEY_BACK, KEY_CHAR = datanet.KEY_BACK, datanet.KEY_CHAR
local TOP, BOTTOM = datanet.TOP, datanet.BOTTOM

local function Letter(key, char)
	return key == KEY_CHAR and char and char:lower() or nil
end

--- The tier a session works at: its card's, or (holding a key on a stick with no card) above every tier.
local function SessionTier(session)
	if (session.cert) then
		return datanet.HasScope(session.cert.scopes, "*") and 5 or (tonumber(session.cert.tier) or 0)
	end

	return 5
end

-- ------------------------------------------------------------------ issuing

-- People near enough the device to be handed a card: who it's written for.
local function NearbyPeople(session)
	local list = {}
	local origin = session.device:GetPos()

	for _, client in ipairs(player.GetAll()) do
		local character = client:GetCharacter()

		if (character and client:Alive() and client:GetPos():DistToSqr(origin) < 160 * 160) then
			list[#list + 1] = {
				text = datanet.Columns({string.upper(datanet.Clean(character:GetName(), 30)), 30},
					{tostring(character:GetData("cid", "")), 8}),
				sub = {char = character:GetID(), name = character:GetName(), number = tostring(character:GetData("cid", ""))},
			}
		end
	end

	return list
end

-- The cards the operator could have written: theirs in hand, or a new one printed here.
local function WritableCards(session)
	local items = {{text = "PRINT A NEW CARD", bPrint = true}}

	for _, held in ipairs(datanet.CardsCarried(session.operator)) do
		items[#items + 1] = {text = "OVERWRITE " .. datanet.DescribeCard(held.card), held = held}
	end

	return items
end

local function TierItems(session, key)
	local items = {}
	local own = SessionTier(session)

	for _, preset in ipairs(datanet.TiersOf(key.realm)) do
		if (preset.tier < own) then
			items[#items + 1] = {text = preset.name, preset = preset}
		end
	end

	return items
end

local function KeyItems(session, bIssuing)
	local items = {}
	local sealed = {}

	for _, kid in ipairs(datanet.DeviceKeys(session.device)) do
		sealed[kid] = true
	end

	for _, key in ipairs(datanet.KeysAt(session.device)) do
		if (!bIssuing or !key.retired) then
			items[#items + 1] = {
				text = datanet.Columns({key.id, 8}, {key.name, 22}, {datanet.RealmName(key.realm), 14},
					{sealed[key.id] and "SEALED HERE" or "ON STICK", 11}),
				key = key,
			}
		end
	end

	return items
end

datanet.RegisterPage("issue", {
	Draw = function(session, state, screen)
		local key = datanet.GetKey(state.key)

		datanet.Title(screen, "ISSUE A CARD", key and ("WITH " .. key.name) or nil)

		if (!key) then
			screen:Text(4, TOP + 2, "NO KEY HERE TO SIGN WITH.", ALERT)
			datanet.Hints(screen, "[BKSP] BACK")
			return
		end

		local y = TOP + 2

		if (state.sub) then
			screen:Text(4, y, "FOR    " .. string.upper(datanet.Clean(state.sub.name, 40)), DIM)
			y = y + 1
		end

		if (state.preset) then
			screen:Text(4, y, "AS     " .. state.preset.name, DIM)
			y = y + 1
		end

		y = y + 1

		if (!state.sub) then
			screen:Text(4, y, "WHO IS IT FOR? (THEY STAND HERE)", NORMAL)
			datanet.DrawList(screen, state, NearbyPeople(session), y + 1, BOTTOM - y)
		elseif (!state.preset) then
			screen:Text(4, y, "AT WHICH TIER?", NORMAL)
			datanet.DrawList(screen, state, TierItems(session, key), y + 1, BOTTOM - y)
		else
			screen:Text(4, y, "ON WHICH CARD?", NORMAL)
			datanet.DrawList(screen, state, WritableCards(session), y + 1, BOTTOM - y)
		end

		datanet.Hints(screen, "[ENTER] CHOOSE  [BKSP] BACK")
	end,
	Key = function(session, state, key, char)
		local signer = datanet.GetKey(state.key)

		if (key == KEY_BACK) then
			if (state.preset) then
				state.preset, state.sel = nil, 1
			elseif (state.sub) then
				state.sub, state.sel = nil, 1
			else
				datanet.Pop(session)
			end

			return
		end

		if (!signer) then
			return
		end

		if (!state.sub) then
			local chosen = datanet.ListKey(state, NearbyPeople(session), key, char, 8)

			if (chosen) then
				state.sub, state.sel = chosen.sub, 1
			end
		elseif (!state.preset) then
			local chosen = datanet.ListKey(state, TierItems(session, signer), key, char, 8)

			if (chosen) then
				state.preset, state.sel = chosen.preset, 1
			end
		else
			local chosen = datanet.ListKey(state, WritableCards(session), key, char, 8)

			if (!chosen) then
				return
			end

			local card

			if (chosen.bPrint) then
				card = datanet.PrintCard(session.operator, signer, state.sub, state.preset.tier, datanet.By(session).name,
					session.device)
				session.device:EmitSound("buttons/button4.wav", 60, 90)
			else
				card = datanet.IssueCard(signer, chosen.held.item, state.sub, state.preset.tier, datanet.By(session).name,
					session.device)
			end

			datanet.Audit(session.device, datanet.By(session), "card issued", "CARD " .. datanet.DescribeCard(card)
				.. " ISSUED WITH " .. signer.id)
			datanet.Pop(session)
			datanet.Say(session, "CARD " .. card.cert.serial .. " ISSUED TO " .. string.upper(datanet.Clean(state.sub.name, 24))
				.. " AS " .. state.preset.name .. ".")
		end
	end,
})

-- ------------------------------------------------------------------ revoking and freeing

local function IssuedItems(session)
	local replica = datanet.View(session.device, "issued")
	local revocations = datanet.View(session.device, "revocations")
	local items = {}

	for _, row in ipairs(replica and datanet.ReplicaRows(replica, "issued") or {}) do
		local bRevoked = revocations and datanet.ReplicaGet(revocations, "revocations", row.key) != nil

		items[#items + 1] = {
			text = datanet.Columns({row.key, 8}, {string.upper(datanet.Clean(row.data.name or "", 22)), 22},
				{row.data.tier or "", 14}, {bRevoked and "REVOKED" or "LIVE", 8}),
			serial = row.key, row = row.data, style = bRevoked and DIM or NORMAL, bRevoked = bRevoked,
		}
	end

	return items
end

local function TierNamed(realm, name)
	for _, preset in ipairs(datanet.TiersOf(realm)) do
		if (preset.name == name) then
			return preset.tier
		end
	end

	return 0
end

datanet.RegisterPage("revoke", {
	Draw = function(session, state, screen)
		local items = IssuedItems(session)
		local source, style = datanet.SourceLine(session.device, "issued")

		datanet.Title(screen, "REVOKE A CARD", source)
		screen:Text(4, TOP + 1, datanet.Columns({"CARD", 8}, {"FOR", 22}, {"TIER", 14}, {"", 8}), DIM)

		if (style == ALERT) then
			screen:Text(4, TOP + 3, "NOTHING ANSWERS: NO RECORD OF CARDS HERE.", ALERT)
		end

		datanet.DrawList(screen, state, items, TOP + 2, BOTTOM - TOP - 1)
		datanet.Hints(screen, "[ENTER] REVOKE  [BKSP] BACK")
	end,
	Key = function(session, state, key, char)
		local chosen = datanet.BrowseKey(session, state, key, char, IssuedItems(session), BOTTOM - TOP - 1)

		if (!chosen) then
			return
		elseif (chosen.bRevoked) then
			datanet.Say(session, "ALREADY REVOKED.", DIM)
			return
		elseif (TierNamed(datanet.DeviceRealm(session.device), chosen.row.tier) >= SessionTier(session)) then
			datanet.Say(session, "THAT CARD IS NOT BELOW YOURS.", ALERT)
			return
		end

		local where = datanet.Revoke(session.device, chosen.serial, "card", chosen.row.name, "REVOKED AT "
			.. datanet.NodeID(session.device), datanet.By(session).name)

		if (!where) then
			datanet.Say(session, "NOTHING ANSWERS. NOT REVOKED.", ALERT)
			return
		end

		datanet.Audit(session.device, datanet.By(session), "card revoked", "CARD " .. chosen.serial .. " ("
			.. string.upper(chosen.row.name or "") .. ") REVOKED")
		datanet.Say(session, "CARD " .. chosen.serial .. " REVOKED" .. (where == "local" and
			" HERE. IT GOES OUT WHEN THIS NODE NEXT MEETS A HUB." or "."))
	end,
})

local function FreeItems(session)
	local items = {}

	for _, held in ipairs(datanet.CardsCarried(session.operator)) do
		if (held.card) then
			items[#items + 1] = {
				text = datanet.DescribeCard(held.card) .. (held.item:GetData("held") and "  HELD" or
					(held.item:GetData("pin") and "  PIN SET" or "  NO PIN")),
				held = held,
			}
		end
	end

	return items
end

datanet.RegisterPage("free", {
	Draw = function(session, state, screen)
		datanet.Title(screen, "FREE A CARD")
		screen:Text(4, TOP + 1, "CLEARS ITS PIN AND ITS WRONG TRIES. THE CARD MUST BE IN YOUR HAND.", DIM)
		datanet.DrawList(screen, state, FreeItems(session), TOP + 3, BOTTOM - TOP - 2)
		datanet.Hints(screen, "[ENTER] FREE  [BKSP] BACK")
	end,
	Key = function(session, state, key, char)
		local chosen = datanet.BrowseKey(session, state, key, char, FreeItems(session), BOTTOM - TOP - 2)

		if (!chosen) then
			return
		end

		local cert = chosen.held.card.cert

		if ((tonumber(cert.tier) or 0) >= SessionTier(session)) then
			datanet.Say(session, "THAT CARD IS NOT BELOW YOURS.", ALERT)
			return
		end

		chosen.held.item:SetData("pin", nil)
		chosen.held.item:SetData("tries", 0)
		chosen.held.item:SetData("held", nil)
		datanet.Audit(session.device, datanet.By(session), "card freed", "PIN OF CARD " .. cert.serial .. " CLEARED")
		datanet.Say(session, "CARD " .. cert.serial .. " FREED. IT TAKES A NEW PIN AT ITS NEXT USE.")
	end,
})

local function PersonnelItems(session)
	local items = {}
	local keys = datanet.KeysAt(session.device)

	if (#keys > 0) then
		items[#items + 1] = {text = "1  ISSUE A CARD", page = "issue"}
		items[#items + 1] = {text = "2  FREE A HELD CARD", page = "free"}
	end

	items[#items + 1] = {text = (#items + 1) .. "  REVOKE A CARD", page = "revoke"}

	return items
end

datanet.RegisterPage("personnel", {
	Draw = function(session, state, screen)
		local keys = datanet.KeysAt(session.device)

		datanet.Title(screen, "PERSONNEL")
		screen:Text(4, TOP + 1, #keys > 0 and ("THIS NODE ISSUES WITH " .. keys[1].name)
			or "NO ISSUING KEY HERE: CARDS CAN ONLY BE REVOKED.", DIM)
		datanet.DrawList(screen, state, PersonnelItems(session), TOP + 3, BOTTOM - TOP - 2)
		datanet.Hints(screen, "[1-9/ENTER] OPEN  [BKSP] BACK")
	end,
	Key = function(session, state, key, char)
		local chosen = datanet.BrowseKey(session, state, key, char, PersonnelItems(session), BOTTOM - TOP - 2, true)

		if (chosen) then
			local first = datanet.KeysAt(session.device)[1]

			datanet.Push(session, chosen.page, {key = first and first.id})
		end
	end,
})

datanet.RegisterApp({
	id = "personnel",
	name = "PERSONNEL",
	order = 30,
	scope = "personnel",
	Open = function(session)
		datanet.Push(session, "personnel")
	end,
})

-- ------------------------------------------------------------------ keys

local function StickData(session)
	local stick = datanet.Fitted(session.device, "stick")

	return stick and stick.data or nil
end

local function CanAdminKeys(session)
	return datanet.SessionHas(session, "keys.admin") or !datanet.IsClaimed(session.device) or datanet.CasingOpen(session.device)
end

datanet.RegisterPage("keys", {
	Draw = function(session, state, screen)
		local items = KeyItems(session)

		datanet.Title(screen, "KEYS", StickData(session) and "STICK FITTED" or "NO STICK")
		screen:Text(4, TOP + 1, datanet.Columns({"KEY", 8}, {"NAME", 22}, {"REALM", 14}, {"", 11}), DIM)

		if (#items == 0) then
			screen:Text(4, TOP + 3, "NO KEYS HERE OR ON A STICK.", DIM)
		end

		datanet.DrawList(screen, state, items, TOP + 2, BOTTOM - TOP - 2)
		screen:Text(2, BOTTOM, "[C] COPY [I] INSTALL [N] NEW [R] REVOKE [P] PRINT [O] ROTATE", DIM)
		datanet.Hints(screen, "[BKSP] BACK")
	end,
	Key = function(session, state, key, char)
		local items = KeyItems(session)
		local letter = Letter(key, char)

		if (!letter) then
			datanet.BrowseKey(session, state, key, char, items, BOTTOM - TOP - 2)
			return
		end

		local chosen = items[state.sel or 1]
		local subject = chosen and chosen.key

		if (!subject) then
			return
		end

		local stick = StickData(session)

		if (letter == "c") then
			if (!stick) then
				datanet.Say(session, "FIT A STICK FIRST.", ALERT)
			elseif (!datanet.SessionHas(session, "keys.export")) then
				datanet.Say(session, "THIS CARD MAY NOT EXPORT KEYS.", ALERT)
			else
				stick.keys = stick.keys or {}

				if (!table.HasValue(stick.keys, subject.id)) then
					table.insert(stick.keys, subject.id)
				end

				datanet.QueueSave()
				datanet.Audit(session.device, datanet.By(session), "key exported", "KEY " .. subject.id .. " ("
					.. subject.name .. ") COPIED TO A STICK", true)
				datanet.Say(session, subject.name .. " COPIED TO THE STICK.")
			end
		elseif (letter == "i") then
			if (!CanAdminKeys(session)) then
				datanet.Say(session, "THIS CARD MAY NOT INSTALL KEYS.", ALERT)
			else
				datanet.SealKey(session.device, subject.id)
				datanet.Audit(session.device, datanet.By(session), "key installed", "KEY " .. subject.id .. " ("
					.. subject.name .. ") SEALED HERE", true)
				datanet.Say(session, subject.name .. " SEALED INTO THIS NODE.")
			end
		elseif (letter == "n") then
			if (!stick) then
				datanet.Say(session, "FIT A STICK FIRST: THE NEW KEY GOES ONTO IT.", ALERT)
			elseif (!CanAdminKeys(session) and datanet.IsClaimed(session.device)) then
				datanet.Say(session, "THIS CARD MAY NOT MAKE KEYS.", ALERT)
			else
				datanet.Push(session, "newkey", {parent = subject.id})
			end
		elseif (letter == "r") then
			if (!datanet.SessionHas(session, "keys.revoke")) then
				datanet.Say(session, "THIS CARD MAY NOT REVOKE KEYS.", ALERT)
			elseif (!subject.parent) then
				datanet.Say(session, "A ROOT CAN'T BE REVOKED: ITS REALM WOULD END.", ALERT)
			else
				local where = datanet.Revoke(session.device, subject.id, "key", subject.name, "KEY REVOKED AT "
					.. datanet.NodeID(session.device), datanet.By(session).name)

				datanet.Say(session, where and (subject.name .. " REVOKED: EVERY CARD IT SIGNED IS DEAD WHERE THIS IS HEARD.")
					or "NOTHING ANSWERS. NOT REVOKED.", where and BRIGHT or ALERT)
			end
		elseif (letter == "p") then
			-- a key is the authority: holding one is enough to sign with it
			datanet.Push(session, "issue", {key = subject.id})
		elseif (letter == "o") then
			if (!datanet.SessionHas(session, "keys.admin")) then
				datanet.Say(session, "THIS CARD MAY NOT ROTATE KEYS.", ALERT)
			elseif (subject.parent or !table.HasValue(datanet.DeviceKeys(session.device), subject.id)) then
				datanet.Say(session, "ONLY A ROOT SEALED IN THIS NODE CAN BE ROTATED HERE.", ALERT)
			elseif (state.confirm != subject.id) then
				state.confirm = subject.id
				datanet.Say(session, "[O] AGAIN: ITS CARDS DIE WHEREVER THIS IS HEARD.", ALERT)
			else
				state.confirm = nil

				local new = datanet.RotateRoot(session.device, subject, datanet.By(session))

				datanet.Say(session, new and (subject.name .. " ROTATED: NOW " .. new.id .. ". ISSUE CARDS AGAIN.")
					or "IT COULD NOT BE ROTATED.", new and BRIGHT or ALERT)
			end
		end
	end,
})

local function NewKeyTiers(parent)
	local items = {}

	for _, preset in ipairs(datanet.TiersOf(parent.realm)) do
		if (preset.tier < 4) then
			items[#items + 1] = {text = "UP TO " .. preset.name, preset = preset}
		end
	end

	return items
end

datanet.RegisterPage("newkey", {
	Draw = function(session, state, screen)
		local parent = datanet.GetKey(state.parent)

		datanet.Title(screen, "NEW ISSUING KEY", parent and ("UNDER " .. parent.name) or nil)

		if (!state.name) then
			screen:Text(4, TOP + 2, "NAME IT:", NORMAL)
			datanet.DrawInput(screen, state, 4, TOP + 3, 24, 24)
			datanet.InputHints(screen, state, "[TYPE] NAME", "[ENTER] NEXT")
		else
			screen:Text(4, TOP + 2, "IT MAY ISSUE CARDS:", NORMAL)
			datanet.DrawList(screen, state, NewKeyTiers(parent), TOP + 3, 6)
			datanet.Hints(screen, "[ENTER] MAKE  [BKSP] BACK")
		end
	end,
	Key = function(session, state, key, char)
		local parent = datanet.GetKey(state.parent)
		local stick = StickData(session)

		if (!parent or !stick) then
			datanet.Pop(session)
			return
		end

		if (!state.name) then
			local result = datanet.InputKey(state, key, char, 24, "[%w %-]")

			if (result == "back") then
				datanet.Pop(session)
			elseif (result == "submit" and (state.input or ""):find("%S")) then
				state.name, state.input, state.sel = state.input, nil, 1
			end

			return
		end

		if (key == KEY_BACK) then
			state.name = nil
			return
		end

		local chosen = datanet.ListKey(state, NewKeyTiers(parent), key, char, 6)

		if (!chosen) then
			return
		end

		local scopes = {}

		for _, preset in ipairs(datanet.TiersOf(parent.realm)) do
			if (preset.tier <= chosen.preset.tier) then
				for _, scope in ipairs(preset.scopes) do
					if (!table.HasValue(scopes, scope)) then
						scopes[#scopes + 1] = scope
					end
				end
			end
		end

		local made = datanet.CreateKey(state.name, parent, scopes)

		stick.keys = stick.keys or {}
		table.insert(stick.keys, made.id)
		datanet.QueueSave()
		datanet.Write(session.device, "authorities", made.id, {name = made.name, parent = parent.id,
			tier = chosen.preset.name, by = datanet.By(session).name, time = os.time()})
		datanet.Audit(session.device, datanet.By(session), "key made", "ISSUING KEY " .. made.id .. " (" .. made.name
			.. ") MADE UNDER " .. parent.id .. " ONTO A STICK", true)
		datanet.Pop(session)
		datanet.Say(session, "KEY " .. made.id .. " " .. made.name .. " IS ON THE STICK. INSTALL IT WHERE IT SHOULD ISSUE.")
	end,
})

datanet.RegisterDataset("authorities", {
	title = "AUTHORITIES",
	columns = {"name", "parent", "tier", "by", "time"},
	read = "net.read", write = "keys.admin",
})

datanet.RegisterApp({
	id = "keys",
	name = "KEYS",
	order = 60,
	-- a key on a fitted stick is the authority: it needs no card
	public = true,
	CanOpen = function(session)
		return datanet.SessionHas(session, "keys.admin") or #datanet.StickKeys(session.device) > 0
			or datanet.CasingOpen(session.device)
	end,
	Open = function(session)
		datanet.Push(session, "keys")
	end,
})

-- ------------------------------------------------------------------ trust

local function TrustItems(session)
	local items = {}

	for kid in SortedPairs(datanet.Trust(session.device)) do
		items[#items + 1] = {
			text = datanet.Columns({kid, 8}, {datanet.RealmName(kid), 24},
				{kid == datanet.DeviceRealm(session.device) and "ITS OWN REALM" or "", 16}),
			kid = kid,
		}
	end

	return items
end

local function CanTrust(session)
	return datanet.SessionHas(session, "net.configure") or datanet.CasingOpen(session.device)
end

datanet.RegisterPage("trust", {
	Draw = function(session, state, screen)
		datanet.Title(screen, "TRUST", "CARDS OF THESE REALMS PASS HERE")
		datanet.DrawList(screen, state, TrustItems(session), TOP + 2, BOTTOM - TOP - 2)
		screen:Text(2, BOTTOM, "[E] ROOT TO STICK  [A] ADD FROM STICK  [D] DROP", DIM)
		datanet.Hints(screen, "[BKSP] BACK")
	end,
	Key = function(session, state, key, char)
		local items = TrustItems(session)
		local letter = Letter(key, char)
		local stick = StickData(session)

		if (!letter) then
			datanet.BrowseKey(session, state, key, char, items, BOTTOM - TOP - 2)
			return
		elseif (!CanTrust(session)) then
			datanet.Say(session, "THIS CARD MAY NOT CHANGE WHAT THIS NODE TRUSTS.", ALERT)
			return
		end

		if (letter == "e") then
			if (!stick or !items[state.sel or 1]) then
				datanet.Say(session, "FIT A STICK FIRST.", ALERT)
				return
			end

			stick.roots = stick.roots or {}

			if (!table.HasValue(stick.roots, items[state.sel or 1].kid)) then
				table.insert(stick.roots, items[state.sel or 1].kid)
			end

			datanet.QueueSave()
			datanet.Say(session, datanet.RealmName(items[state.sel or 1].kid) .. " IS ON THE STICK.")
		elseif (letter == "a") then
			if (!stick) then
				datanet.Say(session, "FIT A STICK FIRST.", ALERT)
				return
			end

			local added = {}

			for _, kid in ipairs(stick.roots or {}) do
				if (datanet.GetKey(kid) and !datanet.Trust(session.device)[kid]) then
					added[#added + 1] = kid
				end
			end

			for _, kid in ipairs(stick.keys or {}) do
				local carried = datanet.GetKey(kid)

				if (carried and !datanet.Trust(session.device)[carried.realm] and !table.HasValue(added, carried.realm)) then
					added[#added + 1] = carried.realm
				end
			end

			if (#added == 0) then
				datanet.Say(session, "THE STICK CARRIES NO ROOT THIS NODE DOESN'T TRUST.", DIM)
				return
			end

			session.device.dnet.trust = session.device.dnet.trust or {}

			for _, kid in ipairs(added) do
				session.device.dnet.trust[kid] = true
				datanet.Audit(session.device, datanet.By(session), "trust added", "NOW TRUSTS " .. datanet.RealmName(kid)
					.. " (" .. kid .. ")", true)
			end

			datanet.QueueSave()
			datanet.Say(session, "NOW TRUSTS " .. #added .. " MORE.")
		elseif (letter == "d") then
			local chosen = items[state.sel or 1]

			if (!chosen) then
				return
			elseif (chosen.kid == datanet.DeviceRealm(session.device)) then
				datanet.Say(session, "A NODE ALWAYS TRUSTS ITS OWN REALM.", ALERT)
				return
			end

			session.device.dnet.trust[chosen.kid] = nil
			datanet.QueueSave()
			datanet.Audit(session.device, datanet.By(session), "trust dropped", "NO LONGER TRUSTS " .. datanet.RealmName(chosen.kid))
			datanet.Say(session, "NO LONGER TRUSTS " .. datanet.RealmName(chosen.kid) .. ".")
		end
	end,
})

datanet.RegisterApp({
	id = "trust",
	name = "TRUST",
	order = 62,
	public = true,
	CanOpen = function(session)
		return CanTrust(session) and datanet.IsClaimed(session.device)
	end,
	Open = function(session)
		datanet.Push(session, "trust")
	end,
})

-- ------------------------------------------------------------------ claiming and founding

local function UnclaimedItems(session)
	local items = {}

	for _, id in ipairs(datanet.SegmentMembers(session.device)) do
		local entity = datanet.GetDevice(id)

		if (entity and !datanet.IsClaimed(entity)) then
			items[#items + 1] = {
				text = datanet.Columns({id, 7}, {string.upper(datanet.KindOf(entity).kind), 9}, {datanet.Place(entity), 24}),
				entity = entity,
			}
		end
	end

	return items
end

datanet.RegisterPage("claim", {
	Draw = function(session, state, screen)
		local items = UnclaimedItems(session)

		datanet.Title(screen, "CLAIM NODES", "INTO " .. datanet.RealmName(datanet.DeviceRealm(session.device)))

		if (#items == 0) then
			screen:Text(4, TOP + 2, "EVERY NODE ON THIS SEGMENT BELONGS TO A REALM.", DIM)
		end

		datanet.DrawList(screen, state, items, TOP + 2, BOTTOM - TOP - 1)
		datanet.Hints(screen, "[ENTER] CLAIM  [BKSP] BACK")
	end,
	Key = function(session, state, key, char)
		local chosen = datanet.BrowseKey(session, state, key, char, UnclaimedItems(session), BOTTOM - TOP - 1)

		if (chosen and IsValid(chosen.entity)) then
			datanet.Claim(chosen.entity, datanet.DeviceRealm(session.device))
			datanet.Audit(session.device, datanet.By(session), "node claimed", datanet.NodeID(chosen.entity) .. " CLAIMED")
			datanet.Say(session, datanet.NodeID(chosen.entity) .. " NOW BELONGS TO "
				.. datanet.RealmName(datanet.DeviceRealm(session.device)) .. ".")
		end
	end,
})

datanet.RegisterApp({
	id = "claim",
	name = "CLAIM NODES",
	order = 64,
	scope = "net.configure",
	CanOpen = function(session)
		return datanet.IsClaimed(session.device)
	end,
	Open = function(session)
		datanet.Push(session, "claim")
	end,
})

datanet.RegisterPage("found", {
	Draw = function(session, state, screen)
		datanet.Title(screen, "FOUND AN AUTHORITY")
		screen:Text(4, TOP + 2, "A ROOT KEY IS MADE AND SEALED INTO THIS TERMINAL. IT SIGNS FOR", DIM)
		screen:Text(4, TOP + 3, "EVERYTHING YOUR REALM WILL BE, AND YOU GET ITS FIRST CARD.", DIM)
		screen:Text(4, TOP + 5, "THE REALM'S NAME:", NORMAL)
		datanet.DrawInput(screen, state, 4, TOP + 6, 24, 24)
		datanet.InputHints(screen, state, "[TYPE] NAME", "[ENTER] FOUND")
	end,
	Key = function(session, state, key, char)
		local result = datanet.InputKey(state, key, char, 24, "[%w %-]")

		if (result == "back") then
			datanet.Pop(session)
		elseif (result == "submit" and (state.input or ""):find("%S")) then
			if (datanet.IsClaimed(session.device)) then
				datanet.Pop(session)
				return
			end

			local root = datanet.CreateKey(state.input)
			local character = session.operator:GetCharacter()

			datanet.SealKey(session.device, root.id)

			local card = datanet.PrintCard(session.operator, root, {char = character:GetID(), name = character:GetName(),
				number = ""}, 4, character:GetName(), session.device)

			datanet.Audit(session.device, {name = character:GetName(), card = card.cert.serial}, "founded",
				"AUTHORITY " .. root.name .. " (" .. root.id .. ") FOUNDED")
			datanet.Reset(session)
			datanet.Say(session, root.name .. " FOUNDED. YOUR CARD IS " .. card.cert.serial .. ". LOG IN WITH IT.")
		end
	end,
})

datanet.RegisterApp({
	id = "found",
	name = "FOUND AN AUTHORITY",
	order = 90,
	CanOpen = function(session)
		return !datanet.IsClaimed(session.device) and datanet.KindOf(session.device).kind == "terminal"
	end,
	Open = function(session)
		datanet.Push(session, "found")
	end,
})

-- ------------------------------------------------------------------ THIS NODE: what a reader does

local nodeLines, nodeHints, nodeKey = datanet.NodeDataLines, datanet.NodeHints, datanet.NodeKey

function datanet.CanConfigure(session, entity)
	if (!datanet.IsClaimed(session.device)) then
		return !datanet.IsClaimed(entity)
	end

	return datanet.SessionHas(session, "net.configure") and datanet.DeviceRealm(entity) == datanet.DeviceRealm(session.device)
end

function datanet.NodeDataLines(session, entity, screen, y)
	y = nodeLines(session, entity, screen, y)

	if (datanet.IsClaimed(entity)) then
		screen:Text(4, y - 1, "REALM " .. datanet.RealmName(datanet.DeviceRealm(entity)) .. "   TRUSTS "
			.. table.Count(datanet.Trust(entity)), DIM)
	else
		screen:Text(4, y - 1, "BELONGS TO NO REALM", ALERT)
	end

	local spec = datanet.KindOf(entity)

	if (spec.reader or spec.screen) then
		screen:Text(4, y, "IF NOTHING ANSWERS: " .. datanet.fallbackNames[datanet.Fallback(entity)]
			.. "   RECORD OF ISSUE: " .. (datanet.Setting(entity, "ledger", false) and "CHECKED" or "NOT CHECKED"), NORMAL)
		y = y + 1
	end

	if (spec.kind == "lock") then
		screen:Text(4, y, "OPENS FOR " .. string.upper(datanet.LockNeed(entity)), NORMAL)
		y = y + 1
	end

	if (#datanet.DeviceKeys(entity) > 0) then
		screen:Text(4, y, "HOLDS " .. #datanet.DeviceKeys(entity) .. " KEY(S)", BRIGHT)
		y = y + 1
	end

	if (entity.dnet.outbox and #entity.dnet.outbox > 0) then
		screen:Text(4, y, #entity.dnet.outbox .. " LOG LINES WAITING FOR A HUB", ALERT)
		y = y + 1
	end

	return y + 1
end

function datanet.NodeHints(session, entity)
	local spec = datanet.KindOf(entity)

	if (datanet.CanConfigure(session, entity) and (spec.reader or spec.screen)) then
		return spec.kind == "lock" and "[S] READS [F] FALLBACK [L] RECORD [N] NEED" or "[S] READS [F] FALLBACK [L] RECORD"
	end

	return nodeHints(session, entity)
end

function datanet.NodeKey(session, entity, key, char)
	local letter = Letter(key, char)
	local spec = datanet.KindOf(entity)

	if (letter != "f" and letter != "l" and letter != "n") then
		return nodeKey(session, entity, key, char)
	end

	if (!(spec.reader or spec.screen)) then
		return false
	end

	if (!datanet.CanConfigure(session, entity)) then
		datanet.Say(session, "THIS CARD MAY NOT CONFIGURE THAT NODE.", ALERT)
		return true
	end

	local setting, value

	if (letter == "f") then
		local current = datanet.Fallback(entity)

		setting, value = "fallback", datanet.fallbackOrder[1]

		for i, name in ipairs(datanet.fallbackOrder) do
			if (name == current) then
				value = datanet.fallbackOrder[i % #datanet.fallbackOrder + 1]
			end
		end
	elseif (letter == "l") then
		setting, value = "ledger", !datanet.Setting(entity, "ledger", false)
	elseif (letter == "n" and spec.kind == "lock") then
		local current = datanet.LockNeed(entity)

		setting, value = "need", datanet.lockNeeds[1]

		for i, name in ipairs(datanet.lockNeeds) do
			if (name == current) then
				value = datanet.lockNeeds[i % #datanet.lockNeeds + 1]
			end
		end
	else
		return false
	end

	datanet.SetSetting(entity, setting, value)
	hook.Run("DatanetNodeConfigured", session, entity, setting, value)
	datanet.Audit(session.device, datanet.By(session), "node configured", datanet.NodeID(entity) .. " "
		.. string.upper(setting) .. " SET TO " .. string.upper(tostring(value)))
	datanet.Say(session, datanet.NodeID(entity) .. ": " .. string.upper(setting) .. " NOW " .. string.upper(tostring(
		setting == "fallback" and datanet.fallbackNames[value] or value)) .. ".")

	return true
end

