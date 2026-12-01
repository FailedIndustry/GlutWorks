local PLUGIN = PLUGIN

-- Stocked ration stations. The dispenser entity stays in the schema (its model, display and
-- dispense animation live there); everything about what it holds lives here: a real inventory of
-- goods and token items, a per-station ration config, the operator terminal behind Combine Use,
-- and the stock check/debit its citizen draw now runs. The schema's save/load carries the
-- inventory ID and config with the dispenser's position (sv_schema.lua), because the two have
-- no meaning apart.

--- Whether this player operates a ration station or the depot. On the datanet the machine reads the cards they
--- carry (scopes `econ.ration` and `econ.depot`), never their uniform, with its own fallback; without the datanet,
--- a Combine character or an Administrator. No staff bypass: these are operated as a character, like the city safe.
PLUGIN.operatorScopes = {ix_rationdispenser = "econ.ration", ix_depot_pad = "econ.depot"}

function PLUGIN:IsOperator(client, entity)
	if (!IsValid(client) or !client:IsPlayer() or !client:GetCharacter()) then
		return false
	end

	local datanet = ix.datanet
	local scope = IsValid(entity) and self.operatorScopes[entity:GetClass()]

	if (datanet and datanet.ReaderCheck and scope and entity.dnet) then
		return (datanet.ReaderCheck(entity, client, scope, true))
	end

	return client:IsCombine() or client:Team() == FACTION_ADMIN
end

--- Whether the player stands close enough to act on this entity: eyes to its nearest point,
-- the ix_station/menu reach. Every terminal, seal and import action checks it server-side.
function PLUGIN:InReach(client, entity)
	if (!IsValid(client) or !IsValid(entity)) then
		return false
	end

	local eyes = client:GetShootPos()

	return eyes:DistToSqr(entity:NearestPoint(eyes)) <= self.reach * self.reach
end

--- The ration a fresh station dispenses, reproducing the old free dispenser: supplements and
-- water, and as many tokens as the rationTokens config names at first setup.
function PLUGIN:DefaultRationConfig()
	return {
		contents = {
			{uniqueID = "supplements", amount = 1},
			{uniqueID = "water", amount = 1}
		},
		tokensPerRation = math.Clamp(math.floor(tonumber(ix.config.Get("rationTokens", 20)) or 20), 0, 500),
		interval = 0
	}
end

local function BoundedInt(value, minimum, maximum)
	local number = tonumber(value)

	if (!number or number != math.floor(number) or number < minimum or number > maximum) then
		return
	end

	return number
end

--- A client-sent (or saved) ration config, checked into a clean one, or nil: at most 6 contents
-- entries, each an existing item at 1..50, no item twice; tokensPerRation 0..500; interval
-- 0..86400 (0 = the rationInterval config). Nothing else in the table survives.
function PLUGIN:ValidateRationConfig(raw)
	if (!istable(raw) or !istable(raw.contents) or #raw.contents > 6) then
		return
	end

	local contents = {}
	local seen = {}

	for _, entry in ipairs(raw.contents) do
		local uniqueID = istable(entry) and (entry.uniqueID or entry[1])
		local amount = istable(entry) and BoundedInt(entry.amount or entry[2], 1, 50)

		if (!isstring(uniqueID) or !ix.item.list[uniqueID] or !amount or seen[uniqueID]) then
			return
		end

		seen[uniqueID] = true
		contents[#contents + 1] = {uniqueID = uniqueID, amount = amount}
	end

	local tokens = BoundedInt(raw.tokensPerRation, 0, 500)
	local interval = BoundedInt(raw.interval, 0, 86400)

	if (tokens == nil or interval == nil) then
		return
	end

	return {contents = contents, tokensPerRation = tokens, interval = interval}
end

--- The station's ration config, set up with the defaults the first time it is asked for.
function PLUGIN:GetRationConfig(entity)
	if (!entity.ixRationConfig) then
		entity.ixRationConfig = self:DefaultRationConfig()
	end

	return entity.ixRationConfig
end

--- Replaces the station's config with a validated one and saves the dispensers at once.
-- Returns the config now in force, or nil when the sent one was refused (nothing changed).
function PLUGIN:SetRationConfig(entity, raw)
	local config = self:ValidateRationConfig(raw)

	if (!config) then
		return
	end

	entity.ixRationConfig = config
	Schema:SaveRationDispensers()

	return config
end

--- How long this station puts a CID on cooldown: its own interval, or the rationInterval config.
function PLUGIN:GetRationInterval(entity)
	local interval = self:GetRationConfig(entity).interval

	if (interval and interval > 0) then
		return interval
	end

	return ix.config.Get("rationInterval", 300)
end

--- The station's stocked inventory, or nil while it has none (being made or restored).
function PLUGIN:GetRationStock(entity)
	return entity:GetInventory()
end

--- Gives a station its stock inventory (and, unless one was restored with it, the default
-- config). Called from the dispenser's Initialize; a restored station gets its old inventory
-- back from the schema's LoadRationDispensers instead and never calls this.
function PLUGIN:SetupRationDispenser(entity)
	self:GetRationConfig(entity)

	ix.inventory.New(0, "ration_station", function(inventory)
		inventory.vars.isBag = true
		inventory.vars.isContainer = true
		inventory.vars.isRationStation = true

		if (IsValid(entity)) then
			entity:SetInventory(inventory)
			Schema:SaveRationDispensers()
		end
	end)
end

--- How many of an item the station holds, through ix.stack (stacks count by quantity, plain
-- items one per instance).
function PLUGIN:RationStockCount(entity, uniqueID)
	local inventory = self:GetRationStock(entity)

	if (!inventory) then
		return 0
	end

	return ix.stack.Count(inventory, uniqueID)
end

--- Whether the station's stock covers one ration of its config: every contents entry and the
-- token float (the `token` items in the same inventory; there is no separate number).
function PLUGIN:CanDispenseRation(entity)
	local inventory = self:GetRationStock(entity)

	if (!inventory) then
		return false
	end

	local config = self:GetRationConfig(entity)

	for _, entry in ipairs(config.contents) do
		if (ix.stack.Count(inventory, entry.uniqueID) < entry.amount) then
			return false
		end
	end

	return ix.stack.Count(inventory, "token") >= config.tokensPerRation
end

--- Takes one ration out of the station's stock and puts the CID on cooldown, all or nothing:
-- when the stock cannot cover it, nothing is taken and the card is left alone, so an empty
-- station never eats a citizen's ration. Returns the data the spawned ration item carries
-- ({contents, tokens}, read by schema sh_ration.lua's Open), or nil.
function PLUGIN:CommitRationDraw(entity, cid)
	if (!self:CanDispenseRation(entity)) then
		return
	end

	local inventory = self:GetRationStock(entity)
	local config = self:GetRationConfig(entity)

	for _, entry in ipairs(config.contents) do
		ix.stack.Take(inventory, entry.uniqueID, entry.amount)
	end

	if (config.tokensPerRation > 0) then
		ix.stack.Take(inventory, "token", config.tokensPerRation)
	end

	if (cid) then
		cid:SetData("nextRationTime", os.time() + self:GetRationInterval(entity))
	end

	return {contents = table.Copy(config.contents), tokens = config.tokensPerRation}
end

--- What the operator terminal shows for a station: its state and config, and how much of each
-- stocked item (the configured ones included, at 0 when run out) plus the token float it holds.
function PLUGIN:GetRationTerminalData(entity)
	local config = self:GetRationConfig(entity)
	local inventory = self:GetRationStock(entity)
	local stock = {}
	local listed = {}

	local function Add(uniqueID)
		if (!listed[uniqueID]) then
			listed[uniqueID] = true
			stock[#stock + 1] = {uniqueID = uniqueID, amount = inventory and ix.stack.Count(inventory, uniqueID) or 0}
		end
	end

	if (inventory) then
		for _, item in pairs(inventory:GetItems()) do
			Add(item.uniqueID)
		end
	end

	for _, entry in ipairs(config.contents) do
		Add(entry.uniqueID)
	end

	Add("token")

	return {
		entity = entity,
		enabled = entity:GetEnabled(),
		config = table.Copy(config),
		stock = stock,
		tokens = inventory and math.floor(ix.stack.Count(inventory, "token")) or 0
	}
end

--- Opens the station's stock as ordinary storage for an operator, so goods and tokens are
-- deposited and withdrawn physically under the storage rules. A citizen never becomes a
-- receiver (what every later item move checks), so no client can open the stock this way.
function PLUGIN:OpenRationStock(client, entity)
	if (!IsValid(entity) or entity:GetClass() != "ix_rationdispenser" or !self:IsOperator(client, entity) or
		!self:InReach(client, entity)) then
		return false
	end

	local inventory = self:GetRationStock(entity)

	if (!inventory) then
		return false
	end

	ix.storage.Open(client, inventory, {
		name = "Ration Station Stock",
		entity = entity,
		searchTime = ix.config.Get("containerOpenTime", 0.7)
	})

	return true
end

--- Sends the operator terminal for a station to an operator standing at it (Combine Use on the
-- dispenser). The panel is a Combine terminal, the documented screen-UI exception; citizens
-- keep the draw flow and never see it.
function PLUGIN:OpenRationTerminal(client, entity)
	if (!IsValid(entity) or entity:GetClass() != "ix_rationdispenser" or !self:IsOperator(client, entity) or
		!self:InReach(client, entity)) then
		return false
	end

	netstream.Start(client, "ixRationTerminalOpen", self:GetRationTerminalData(entity))

	return true
end

--- A terminal edit, applied only for an operator still standing at that station, with the
-- config validated whole before anything changes. The enable toggle moved in here from the
-- dispenser's old Combine Use. Returns true when the edit was applied (and saved).
function PLUGIN:ApplyRationTerminal(client, entity, data)
	if (!IsValid(entity) or entity:GetClass() != "ix_rationdispenser" or !istable(data) or
		!self:IsOperator(client, entity) or !self:InReach(client, entity)) then
		return false
	end

	if (data.enabled != nil and !isbool(data.enabled)) then
		return false
	end

	if (!self:SetRationConfig(entity, data)) then
		return false
	end

	if (data.enabled != nil) then
		entity:SetEnabled(data.enabled)
		Schema:SaveRationDispensers()
	end

	return true
end

netstream.Hook("ixRationTerminalSet", function(client, data)
	if (!istable(data)) then
		return
	end

	local entity = data.entity

	if (PLUGIN:ApplyRationTerminal(client, entity, data)) then
		PLUGIN:OpenRationTerminal(client, entity)
	end
end)

netstream.Hook("ixRationTerminalStock", function(client, entity)
	PLUGIN:OpenRationStock(client, entity)
end)
