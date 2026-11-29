-- The scenes the Combine network's tours share. Server only: a tour includes this inside its setup.
-- Each tour starts the player afresh, whatever an earlier tour left: registered as Elena Varga (#48213),
-- on the station's platform, at the clearance the tour asks for, and carrying no card but a live one of
-- their own whose PIN they choose at their next login.
local network = ix.network
local scene = {}

-- The way the player faces, level. (Their eye angles: their forward lags a tick behind a turn.)
local function Ahead(client)
	return Angle(0, client:EyeAngles().y, 0):Forward()
end

-- The player's own record at `clearance`, their pockets emptied of every card but one live card of
-- their own (issued if they have none), its PIN cleared.
local function Ready(client, clearance)
	local character = client:GetCharacter()
	local record = network.GetCharacterRecord(character)
	local own

	for _, carried in ipairs(network.CardsCarried(character)) do
		local card = carried.card

		if (!own and card and card.record == record.id and card.state != "revoked") then
			own = card
		else
			carried.item:Remove()
		end
	end

	if (own) then
		network.ResetPIN(own)
	else
		own = network.IssueCard(record)
		character:GetInventory():Add("cid", 1, network.CardData(own))
	end

	network.SetClearance(record, clearance)

	return record, own
end

--- Readies the player, then, once their papers are in their pockets, calls `build(ctx)` to place what
-- the tour needs. `ctx` has the client, their record and card, and `placed`, what the cleanup removes.
-- Returns the tour's cleanup.
function scene.Start(client, clearance, build)
	local character = client:GetCharacter()
	local arriving = ix.plugin.list.arriving
	local placed, bOver = {}, false

	if (character:GetData("cid", "") == "") then
		arriving:Register(client, character, "Elena Varga", "48213")
	end

	arriving:PutOnPlatform(client)

	-- the papers reach the pockets through the inventory, which can take a moment
	timer.Simple(0.5, function()
		if (bOver or !IsValid(client) or client:GetCharacter() != character) then
			return
		end

		local record, card = Ready(client, clearance or network.CITIZEN)
		build({client = client, record = record, card = card, placed = placed})
	end)

	return function()
		bOver = true

		for _, entity in ipairs(placed) do
			if (IsValid(entity) and entity:GetClass() == "ix_network_terminal") then
				-- a card the terminal printed and nobody took lies at its foot
				for _, near in ipairs(ents.FindInSphere(entity:GetPos(), 120)) do
					local item = near:GetClass() == "ix_item" and near:GetItemTable()

					if (item and item.uniqueID == "cid") then
						near:Remove()
					end
				end
			end

			SafeRemoveEntity(entity)
		end
	end
end

--- Turns the player, before anything is placed, to the nearest way with `room` units clear to walk, so a
-- field set ahead can be walked through and past: the platform faces the intake desk a few steps off.
function scene.FaceOpen(ctx, room)
	local client = ctx.client
	local origin = client:GetPos() + Vector(0, 0, 20)
	local yaw = client:EyeAngles().y

	for _, turn in ipairs({0, -90, 90, 180, -45, 45, -135, 135}) do
		local trace = util.TraceHull({start = origin, endpos = origin + Angle(0, yaw + turn, 0):Forward() * room,
			mins = Vector(-16, -16, 0), maxs = Vector(16, 16, 52), filter = client, mask = MASK_PLAYERSOLID})

		if (!trace.Hit) then
			client:SetEyeAngles(Angle(0, yaw + turn, 0))

			return
		end
	end
end

--- Places a `class` `forward` units ahead of the player, `right` to their right and `up` off the floor,
-- turned `yaw` from facing the way they do, for the cleanup to remove. `prepare(entity)`, if given, sets
-- it up before it spawns.
function scene.Place(ctx, class, forward, right, up, yaw, prepare)
	local ahead = Ahead(ctx.client)
	local angle = ahead:Angle()
	local entity = ents.Create(class)

	entity:SetPos(ctx.client:GetPos() + ahead * forward + angle:Right() * right + Vector(0, 0, up))
	entity:SetAngles(Angle(0, angle.y + yaw, 0))

	if (prepare) then
		prepare(entity)
	end

	entity:Spawn()
	ctx.placed[#ctx.placed + 1] = entity

	return entity
end

--- A network terminal facing the player, a step ahead.
function scene.Terminal(ctx, forward, right)
	return scene.Place(ctx, "ix_network_terminal", forward or 60, right or 0, 0, 180)
end

--- A door standing ahead and to the left, facing the player, its handle nearest them, with a Combine lock
-- fitted by the handle as a unit fits one (its light: green open, blue locked, red refused). A lock is only
-- ever on a door: locking it shuts and locks the door, and its sounds play only then. Returns the lock and
-- its door.
function scene.Lock(ctx)
	-- the door's origin is its hinge, halfway up; it reaches 47 units along its left, the handle at 43,
	-- so facing the player its hinge stands 90 to their left and its handle about 47
	local door = scene.Place(ctx, "prop_door_rotating", 70, -90, 55, 180, function(entity)
		entity:SetModel("models/props_c17/door01_left.mdl")
		entity:SetKeyValue("hardware", "1")
		entity:SetKeyValue("distance", "90")
		entity:SetKeyValue("speed", "100")
		entity:SetKeyValue("returndelay", "-1")
		entity:SetKeyValue("spawnflags", "8192") -- a press shuts it as well as opens it
	end)
	door:Activate()

	local lock = ents.Create("ix_combinelock")
	lock:SetPos(door:GetPos())
	lock:Spawn()
	lock:Activate()
	ctx.placed[#ctx.placed + 1] = lock

	-- where a unit aiming at the door's face would fit it
	local position, angles = lock:GetLockPosition(door, door:GetForward():Angle())
	lock:SetDoor(door, position, angles)

	return lock, door
end

--- A forcefield about 3 m ahead across the way, its post to the right, in `mode` (1 off, 2 any live card,
-- 3 unit cards only).
function scene.Field(ctx, mode)
	local field = scene.Place(ctx, "ix_forcefield", 160, 120, 40, 0)
	field:SetMode(mode)

	return field
end

--- `card` lying on the floor `forward` units ahead and `right` to the right, for whoever picks it up.
function scene.FloorCard(ctx, card, forward, right)
	local ahead = Ahead(ctx.client)
	local position = ctx.client:GetPos() + ahead * forward + ahead:Angle():Right() * right + Vector(0, 0, 8)

	ix.item.Spawn("cid", position, function(_, entity)
		if (IsValid(entity)) then
			ctx.placed[#ctx.placed + 1] = entity
		end
	end, angle_zero, network.CardData(card))
end

--- A record of the tours' own, made the first time one asks for it (running `made(record)` then), and
-- after that set back to the clearance and status it started with.
function scene.Record(fields, made)
	local record = network.GetRecord(fields.id)

	if (!record) then
		record = {
			id = fields.id, number = fields.number or "", name = fields.name, clearance = fields.clearance,
			post = fields.clearance, status = fields.status or "CITIZEN", wanted = "", standing = 0, created = os.time()
		}
		network.records[record.id] = record

		if (record.number != "") then
			network.byNumber[record.number] = record.id
		end

		network.SaveRecord(record, true)

		if (made) then
			made(record)
		end
	end

	if (record.status != (fields.status or "CITIZEN") or record.wanted != "") then
		record.status = fields.status or "CITIZEN"
		record.wanted = ""
		network.SaveRecord(record)
	end

	network.SetClearance(record, fields.clearance)

	return record
end

--- A live card on `record` (its newest unrevoked one, else a new one), with `pin` set, or none.
function scene.Card(record, pin)
	local card

	for _, candidate in ipairs(network.GetCards(record)) do
		if (candidate.state != "revoked") then
			card = candidate
			break
		end
	end

	card = card or network.IssueCard(record)
	network.ResetPIN(card)

	if (pin) then
		network.SetPIN(card, pin)
	end

	return card
end

--- Puts `card` in the player's pockets, as if they'd taken it from its owner.
function scene.Give(ctx, card)
	ctx.client:GetCharacter():GetInventory():Add("cid", 1, network.CardData(card))
end

--- Tomas Kerr, #31907: a citizen on file as malcompliant, with an infraction a unit filed.
function scene.Kerr()
	return scene.Record({id = 990001, number = "31907", name = "Tomas Kerr", clearance = network.CITIZEN,
		status = "MALCOMPLIANT"}, function(record)
		network.AddEntry(record, "infraction", -10, "Refused inspection at the checkpoint.", {
			record = {id = 0, number = "", name = "MPF-UNION.04512", clearance = network.UNIT}, card = "",
			node = {id = "T-0A11"}
		})
	end)
end

--- MPF-RCT.66261, a unit: a designation and no citizen number, as every unit has.
function scene.Unit()
	return scene.Record({id = 990766, name = "MPF-RCT.66261", clearance = network.UNIT})
end

--- MPF-CmD.20410, a commander.
function scene.Commander()
	return scene.Record({id = 990767, name = "MPF-CmD.20410", clearance = network.COMMAND})
end

return scene
