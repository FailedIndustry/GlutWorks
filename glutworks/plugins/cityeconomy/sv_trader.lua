local PLUGIN = PLUGIN

-- Off-map trade caches: physical drop boxes whose token pool is the `token` items sitting in
-- each cache's own inventory. Selling moves physical tokens out of that cache into the seller's
-- pockets (goods leave off-map); buying moves physical tokens out of the buyer's pockets into
-- that cache and gives the bought item. Nothing mints tokens on trade: when a cache runs dry,
-- it stops buying until someone buys from it or staff restocks it.

local function IsAmount(value)
	return isnumber(value) and value == value and value != math.huge and value != -math.huge
end

local function ItemName(uniqueID)
	local itemTable = gr.item.list[uniqueID]

	return itemTable and itemTable.name or uniqueID
end

local function TraderUnit(uniqueID)
	return gr.stack and gr.stack.IsStackable(uniqueID) and gr.stack.GetTradeAmount(uniqueID) or 1
end

--- Physical tokens currently sitting in a cache's inventory (integer, never negative).
function PLUGIN:GetCacheTokens(cache)
	if (!IsValid(cache) or cache:GetClass() != "gr_trade_cache") then
		return 0
	end

	local inventory = cache:GetInventory()

	if (!inventory or !gr.stack) then
		return 0
	end

	return math.max(math.floor(gr.stack.Count(inventory, "token")), 0)
end

--- One-time physical token seed for a newly placed cache (never runs on restored caches).
function PLUGIN:SeedCache(cache)
	if (!IsValid(cache) or !cache.grNeedsSeed) then
		return 0
	end

	local inventory = cache:GetInventory()

	if (!inventory or !gr.stack) then
		return 0
	end

	cache.grNeedsSeed = false

	local seed = math.max(math.floor(tonumber(gr.config.Get("traderFundsSeed", 2000)) or 0), 0)

	if (seed > 0) then
		gr.stack.Give(inventory, "token", seed)
	end

	return seed
end

--- Whether this player may trade at this cache now: alive, in character, free to act, in reach.
function PLUGIN:CanUseCache(client, cache)
	if (!IsValid(client) or !client:IsPlayer() or !IsValid(cache) or cache:GetClass() != "gr_trade_cache") then
		return false
	end

	if (!client:Alive() or !client:GetCharacter() or client:IsRestricted() or IsValid(client.grRagdoll)) then
		return false
	end

	return self:InReach(client, cache)
end

function PLUGIN:SendCacheState(client, cache, hookName)
	netstream.Start(client, hookName or "grTraderState", {
		entity = cache,
		funds = self:GetCacheTokens(cache)
	})
end

--- Opens the worldui trade panel beside a cache for a player in reach.
function PLUGIN:OpenCache(client, cache)
	if (!self:CanUseCache(client, cache)) then
		return false
	end

	client.grTraderCache = cache
	self:SendCacheState(client, cache, "grTraderOpen")

	return true
end

--- Opens a cache's physical container inventory for staff so tokens can be stocked or drained
-- directly. Players never become storage receivers on a trade cache.
function PLUGIN:OpenCacheStock(client, cache)
	if (!self:CanUseCache(client, cache) or !client:IsAdmin()) then
		return false
	end

	local inventory = cache:GetInventory()

	if (!inventory) then
		return false
	end

	gr.storage.Open(client, inventory, {
		name = "Trade Cache Stock",
		entity = cache,
		searchTime = gr.config.Get("containerOpenTime", 0.7)
	})

	return true
end

--- One sale to a cache: takes one trade unit from the seller and moves `amount` physical
-- `token` items out of this cache's inventory into the seller's pockets. All or nothing.
function PLUGIN:SellToTrader(client, cache, uniqueID)
	if (!self:CanUseCache(client, cache)) then
		return false, ""
	end

	local cacheInventory = cache:GetInventory()
	local price = isstring(uniqueID) and self.traderBuy[uniqueID]
	local character = client:GetCharacter()
	local inventory = character and character:GetInventory()

	if (!cacheInventory or !price or !inventory or !gr.item.list[uniqueID] or !IsAmount(price)) then
		return false, "The trader is not buying that."
	end

	local unit = TraderUnit(uniqueID)

	if (!IsAmount(unit) or unit <= 0 or gr.stack.Count(inventory, uniqueID) < unit) then
		return false, "You do not have that to sell."
	end

	local amount = math.floor(price * unit)

	if (!IsAmount(amount) or amount < 1 or self:GetCacheTokens(cache) < amount) then
		return false, "The cache cannot pay for that."
	end

	-- Debit the cache's physical tokens first, then take the sold good; if taking the good
	-- fails, put the tokens straight back so total tokens are conserved.
	if (!gr.stack.Take(cacheInventory, "token", amount)) then
		return false, "The cache cannot pay for that."
	end

	if (!gr.stack.Take(inventory, uniqueID, unit)) then
		gr.stack.Give(cacheInventory, "token", amount)
		return false, "You do not have that to sell."
	end

	gr.stack.GiveOrDrop(client, "token", amount)
	self:QueueSave()

	return true, "Sold " .. ItemName(uniqueID) .. " for " .. amount .. " tokens."
end

--- One purchase from a cache: moves `amount` physical `token` items from the buyer into this
-- cache's inventory and gives one trade unit of the good. All or nothing.
function PLUGIN:BuyFromTrader(client, cache, uniqueID)
	if (!self:CanUseCache(client, cache)) then
		return false, ""
	end

	local cacheInventory = cache:GetInventory()
	local price = isstring(uniqueID) and self.traderSell[uniqueID]
	local character = client:GetCharacter()
	local inventory = character and character:GetInventory()

	if (!cacheInventory or !price or !inventory or !gr.item.list[uniqueID] or !IsAmount(price)) then
		return false, "The trader is not selling that."
	end

	local unit = TraderUnit(uniqueID)

	if (!IsAmount(unit) or unit <= 0) then
		return false, "The trader is not selling that."
	end

	local amount = math.floor(price * unit)

	if (!IsAmount(amount) or amount < 1 or gr.stack.Count(inventory, "token") < amount) then
		return false, "You cannot pay for that."
	end

	-- Put tokens into the cache first to confirm it has space; roll back if it cannot hold all
	-- of them or if taking from the buyer fails.
	local bDeposited, leftover = gr.stack.Give(cacheInventory, "token", amount)

	if (!bDeposited) then
		local added = amount - math.floor(leftover or 0)

		if (added > 0) then
			gr.stack.Take(cacheInventory, "token", added)
		end

		return false, "The cache has no room for more tokens."
	end

	if (!gr.stack.Take(inventory, "token", amount)) then
		gr.stack.Take(cacheInventory, "token", amount)
		return false, "You cannot pay for that."
	end

	gr.stack.GiveOrDrop(client, uniqueID, unit)
	self:QueueSave()

	return true, "Bought " .. ItemName(uniqueID) .. " for " .. amount .. " tokens."
end

local function HandleTraderAction(client, data, fn)
	if (!istable(data) or (client.grNextTraderTrade or 0) > CurTime()) then
		return
	end

	client.grNextTraderTrade = CurTime() + PLUGIN.traderRequestInterval

	local cache = data.entity
	local uniqueID = data.uniqueID

	if (!PLUGIN:CanUseCache(client, cache) or !isstring(uniqueID)) then
		return
	end

	local bSuccess, text = fn(PLUGIN, client, cache, uniqueID)

	netstream.Start(client, "grTraderResult", bSuccess, text or "")
	PLUGIN:SendCacheState(client, cache)
end

netstream.Hook("grTraderRequest", function(client, cache)
	PLUGIN:OpenCache(client, cache)
end)

netstream.Hook("grTraderSell", function(client, data)
	HandleTraderAction(client, data, PLUGIN.SellToTrader)
end)

netstream.Hook("grTraderBuy", function(client, data)
	HandleTraderAction(client, data, PLUGIN.BuyFromTrader)
end)
