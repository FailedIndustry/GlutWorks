
-- Server half of gr.smelting (data and formats are in sh_smelting.lua).
--
-- A smelter's state lives on the entity as entity.grSmelting:
--   fuel      tenths of an operation of fuel
--   queue     ordered list of {input uniqueID, operations}; the first entry is smelted first
--   output    [resource uniqueID] = tenths of a kg waiting to be collected
--   progress  seconds spent on the current operation
-- All quantities are whole numbers of tenths so nothing is gained or lost to rounding. Inputs and
-- fuel leave the player's inventory through gr.stack.Take and output enters it through
-- gr.stack.Give; an operation consumes exactly one operation of fuel and one queued input and adds
-- that input's yield, and nothing else changes the totals.

gr.smelting.entities = gr.smelting.entities or {}

local FUEL_PER_OPERATION = gr.smelting.FUEL_PER_OPERATION

-- Played at the smelter when its last queued load is done.
gr.smelting.finishSound = "ambient/levels/canals/toxic_slime_sizzle3.wav"

-- Played at the smelter when a choice there goes through, in place of a notice saying so: the smelter's rows
-- and Examine show what changed.
gr.smelting.actionSounds = {
	fuel = "physics/concrete/rock_impact_soft1.wav",
	smelt = "physics/metal/metal_solid_impact_soft1.wav",
	collect = "physics/metal/metal_box_impact_soft2.wav"
}
local ToTenths = gr.smelting.ToTenths

local function NewState()
	return {fuel = 0, queue = {}, output = {}, progress = 0}
end

function gr.smelting.GetConfig(entity)
	local station = entity.GetStationTable and entity:GetStationTable()

	return station and station.smelting
end

function gr.smelting.Register(entity)
	entity.grSmelting = NewState()
	gr.smelting.entities[entity] = true
	gr.smelting.Network(entity)
end

function gr.smelting.Unregister(entity)
	gr.smelting.entities[entity] = nil
end

local function QueuedOperations(state)
	local total = 0

	for _, entry in ipairs(state.queue) do
		total = total + entry[2]
	end

	return total
end

local function OutputTenths(state)
	local total = 0

	for _, tenths in pairs(state.output) do
		total = total + tenths
	end

	return total
end

function gr.smelting.IsEmpty(state)
	return state.fuel == 0 and #state.queue == 0 and next(state.output) == nil
end

--- Whether the smelter can run its next operation: it has fuel, something queued and room for the result.
function gr.smelting.CanRun(entity)
	local state, config = entity.grSmelting, gr.smelting.GetConfig(entity)
	local head = state and state.queue[1]

	if (!head or !config or state.fuel < FUEL_PER_OPERATION) then
		return false
	end

	return OutputTenths(state) + ToTenths(gr.smelting.inputs[head[1]].yield) <= config.output * 10
end

--- Updates the networked tooltip state. Only called when something changed.
function gr.smelting.Network(entity)
	local state, config = entity.grSmelting, gr.smelting.GetConfig(entity)

	entity:SetSmeltFuel(state.fuel)
	entity:SetSmeltContents(gr.smelting.Encode(state.queue, state.output))
	entity:SetSmeltEnd(gr.smelting.CanRun(entity) and CurTime() + config.time - state.progress or 0)
end

--- Runs the smelter for `seconds`, completing as many operations as fit in the time.
-- @treturn number operations completed
function gr.smelting.Advance(entity, seconds)
	local state, config = entity.grSmelting, gr.smelting.GetConfig(entity)

	if (!state or !config) then
		return 0
	end

	if (!gr.smelting.CanRun(entity)) then
		state.progress = 0
		return 0
	end

	local completed = 0
	state.progress = state.progress + seconds

	while (state.progress >= config.time and gr.smelting.CanRun(entity)) do
		local head = state.queue[1]
		local input = gr.smelting.inputs[head[1]]

		state.progress = state.progress - config.time
		state.fuel = state.fuel - FUEL_PER_OPERATION
		state.output[input.result] = (state.output[input.result] or 0) + ToTenths(input.yield)
		head[2] = head[2] - 1

		if (head[2] <= 0) then
			table.remove(state.queue, 1)
		end

		completed = completed + 1
	end

	-- time left over when the smelter runs dry does not carry over to the next operation
	if (!gr.smelting.CanRun(entity)) then
		state.progress = 0
	end

	if (completed > 0) then
		gr.smelting.Network(entity)

		-- the batch is done: everyone near hears it, and the fire (and its smoke) dies down on the clients
		if (#state.queue == 0) then
			entity:EmitSound(gr.smelting.finishSound, 70, math.random(96, 104), 0.9)
		end
	end

	return completed
end

--- Moves as much of a fuel from the inventory into the smelter as it has room for.
-- @treturn bool whether anything was added
-- @treturn string message for the player
function gr.smelting.AddFuel(entity, inventory, uniqueID)
	local value = gr.smelting.fuels[uniqueID]
	local state, config = entity.grSmelting, gr.smelting.GetConfig(entity)
	local itemTable = gr.item.list[uniqueID]

	if (!value or !itemTable) then
		return false, "That cannot be used as fuel."
	end

	-- weighed fuel goes in 0.1 kg steps, anything else whole items at a time (both in tenths of a unit)
	local step = gr.stack.IsStackable(itemTable) and 1 or 10
	local have = ToTenths(gr.stack.Count(inventory, uniqueID))
	local room = math.floor((config.fuel * FUEL_PER_OPERATION - state.fuel) / value)
	local take = math.min(have, room)
	take = take - take % step

	if (have < step) then
		return false, "You do not have any " .. itemTable.name .. "."
	elseif (take <= 0) then
		return false, "The smelter cannot hold any more fuel."
	end

	if (!gr.stack.Take(inventory, uniqueID, take / 10)) then
		return false, "You do not have that much " .. itemTable.name .. "."
	end

	state.fuel = state.fuel + take * value

	return true, "You add " .. gr.smelting.Describe(uniqueID, take) .. " as fuel."
end

--- Queues as many whole operations of an input from the inventory as the smelter has room for.
function gr.smelting.AddInput(entity, inventory, uniqueID)
	local input = gr.smelting.inputs[uniqueID]
	local state, config = entity.grSmelting, gr.smelting.GetConfig(entity)
	local itemTable = gr.item.list[uniqueID]

	if (!input or !itemTable) then
		return false, "That cannot be smelted."
	end

	local perOperation = ToTenths(input.amount)
	local have = ToTenths(gr.stack.Count(inventory, uniqueID))
	local operations = math.min(math.floor(have / perOperation), config.input - QueuedOperations(state))

	if (have < perOperation) then
		return false, "You need at least " .. gr.smelting.Describe(uniqueID, perOperation) .. "."
	elseif (operations <= 0) then
		return false, "The smelter is full."
	end

	local taken = operations * perOperation

	if (!gr.stack.Take(inventory, uniqueID, taken / 10)) then
		return false, "You do not have that much " .. itemTable.name .. "."
	end

	local last = state.queue[#state.queue]

	if (last and last[1] == uniqueID) then
		last[2] = last[2] + operations
	else
		state.queue[#state.queue + 1] = {uniqueID, operations}
	end

	return true, "You put " .. gr.smelting.Describe(uniqueID, taken) .. " in the smelter."
end

--- Gives the finished output to the inventory. Whatever does not fit stays in the smelter.
function gr.smelting.Collect(entity, inventory)
	local state = entity.grSmelting
	local collected = false

	if (next(state.output) == nil) then
		return false, "There is nothing to collect."
	end

	for uniqueID, tenths in SortedPairs(table.Copy(state.output)) do
		local bSuccess, leftover = gr.stack.Give(inventory, uniqueID, tenths / 10)
		local left = bSuccess and 0 or math.Clamp(ToTenths(leftover or tenths / 10), 0, tenths)

		state.output[uniqueID] = left > 0 and left or nil
		collected = collected or left < tenths
	end

	if (!collected) then
		return false, "You have no room for the smelter's output."
	end

	return true, next(state.output) and "You take what fits; the rest stays in the smelter." or "You collect the smelter's output."
end

--- Runs a menu choice made by a player at the smelter. The entity has checked range and state.
function gr.smelting.HandleAction(entity, client, data)
	local inventory = client:GetCharacter():GetInventory()
	local bSuccess, message

	if (data.action == "fuel" and isstring(data.uniqueID)) then
		bSuccess, message = gr.smelting.AddFuel(entity, inventory, data.uniqueID)
	elseif (data.action == "smelt" and isstring(data.uniqueID)) then
		bSuccess, message = gr.smelting.AddInput(entity, inventory, data.uniqueID)
	elseif (data.action == "collect") then
		bSuccess, message = gr.smelting.Collect(entity, inventory)
	else
		return
	end

	if (bSuccess) then
		gr.smelting.Network(entity)

		-- inventories are saved immediately, so the smelter is too: a crash must not undo one side only
		if (gr.station) then
			gr.station.Save()
		end
	end

	-- what went through is heard; only a refusal, or output left behind for want of room, is said
	if (bSuccess) then
		entity:EmitSound(gr.smelting.actionSounds[data.action], 60, math.random(95, 105), 0.7)
	end

	if (message and (!bSuccess or (data.action == "collect" and next(entity.grSmelting.output) != nil))) then
		client:Notify(message)
	end
end

--- A copy of the smelter's state for saving, or nil when it is empty.
function gr.smelting.Serialize(entity)
	local state = entity.grSmelting

	if (!state or gr.smelting.IsEmpty(state)) then
		return nil
	end

	return table.Copy(state)
end

--- Restores a saved state, dropping anything that no longer exists in the definitions above.
function gr.smelting.Restore(entity, data)
	if (!entity.grSmelting or !istable(data)) then
		return
	end

	local state = NewState()
	state.fuel = math.max(math.floor(tonumber(data.fuel) or 0), 0)
	state.progress = math.max(tonumber(data.progress) or 0, 0)

	for _, entry in ipairs(istable(data.queue) and data.queue or {}) do
		local count = istable(entry) and math.floor(tonumber(entry[2]) or 0)

		if (count and count > 0 and gr.smelting.inputs[entry[1]] and gr.item.list[entry[1]]) then
			state.queue[#state.queue + 1] = {entry[1], count}
		end
	end

	for uniqueID, tenths in pairs(istable(data.output) and data.output or {}) do
		tenths = math.floor(tonumber(tenths) or 0)

		if (isstring(uniqueID) and gr.item.list[uniqueID] and tenths > 0) then
			state.output[uniqueID] = tenths
		end
	end

	entity.grSmelting = state
	gr.smelting.Network(entity)
end

timer.Create("grSmelting", 1, 0, function()
	for entity in pairs(gr.smelting.entities) do
		if (IsValid(entity)) then
			gr.smelting.Advance(entity, 1)
		else
			gr.smelting.entities[entity] = nil
		end
	end
end)
