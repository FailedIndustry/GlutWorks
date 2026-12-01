local PLUGIN = PLUGIN

PLUGIN.name = "City Economy"
PLUGIN.author = "GlutWorks"
PLUGIN.description = "Physical tokens replace character money; salaries, stocked ration stations, a shipping depot and off-map trade caches move tokens and goods as items."
PLUGIN.readme = [[
Money is physical. A character's money is the `token` items in their inventory (one merging stack,
counted through `ix.stack`), and the character money methods Helix defines
(`helix/gamemode/core/libs/sh_currency.lua`, over the `money` character var in
`helix/gamemode/core/libs/sh_character.lua`) are wrapped here so every existing caller — business,
vendors, doors, the vending machine, `/DropMoney`, storage money — moves token items instead of a
number. Nothing here creates a city ledger: the city's reserve is whatever token items sit in an
`ix_city_safe`, a staff-placed container only Combine characters can open, and salaries move tokens
out of the nearest stocked safe. Tokens otherwise enter and leave only through the trade mechanisms
that move items (later economy work); the wrapped `GiveMoney` still mints when a caller with no
physical source uses it (vendor sales, door sales, admin commands), which is the documented faucet
those callers always were.

The legacy `money` character var is kept only for migration: on `CharacterLoaded` a positive legacy
balance is granted once as tokens (char data `tokensMigrated`) and the var is zeroed through the
original setter. Stock Helix `SetMoney` could take a character negative — `TakeMoney` subtracted
without checking — but every in-repo caller checks `HasMoney` first, so the physical `TakeMoney`
takes only what is held and balances never go below zero. Helix container money (the number an
`ix_container` holds, deposited through the storage panel) still works through the wrapped methods:
depositing burns held tokens into the container's number and withdrawing mints them back out of it,
so a container's number is a token float of its own. Containers can also simply hold token items.

With config `cityPayFromSafe` off, salaries fall back to stock Helix behaviour, which now means the
salary timer's `GiveMoney` grants physical tokens from nowhere: a staff escape hatch, and a faucet.
]]

-- The city safe's model and inventory size. The entity file repeats the model, because entity files
-- cannot see this one.
PLUGIN.safeModel = "models/props_junk/wood_crate002a.mdl"
PLUGIN.safeWidth = 6
PLUGIN.safeHeight = 4

-- A ration station's stock inventory (the schema's ix_rationdispenser, stocked by this plugin)
-- and the model a shipping crate uses: the wooden crate Helix containers already register, so a
-- prop of that model is an ordinary container and only the ix_shipping_crate entity seals.
PLUGIN.rationWidth = 8
PLUGIN.rationHeight = 6
PLUGIN.crateModel = "models/props_junk/wood_crate001a.mdl"
PLUGIN.crateWidth = 4
PLUGIN.crateHeight = 4
-- The off-map trader's drop cache: the HL2 item crate Helix containers already register (5x3),
-- distinct from both the wooden shipping crate and the city safe. Its token pool is the
-- physical token items sitting in its inventory.
PLUGIN.cacheModel = "models/items/item_item_crate.mdl"
PLUGIN.cacheWidth = 5
PLUGIN.cacheHeight = 3
-- How far from a depot pad a sealed crate still ships, and how close a player must be to a
-- station, crate, pad or trade cache to act on it (the ix_station/menu reach).
PLUGIN.depotRadius = 256
PLUGIN.reach = 128
PLUGIN.traderRequestInterval = 0.25
PLUGIN.traderPanelRows = 12
PLUGIN.traderPanelRefresh = 0.5

if (ix.inventory and ix.inventory.Register) then
	ix.inventory.Register("ration_station", PLUGIN.rationWidth, PLUGIN.rationHeight, true)
end

-- What the depot can import: uniqueID -> quantity in one order (one arriving crate). Only items
-- with an ITEM.price can be ordered; an order costs ceil(price x quantity x depotImportMarkup)
-- physical tokens, paid out of the nearest stocked city safe (city funds, never the orderer's
-- pockets). There is no matching export price table: what a sealed crate earns at departure is
-- its contents' ITEM.price value minus the levy, so this list only names what can arrive.
PLUGIN.importGoods = {
	metropolice_supplements = 10,
	chinese_takeout = 5,
	bandage = 5,
	health_vial = 2,
	metal_scrap = 10
}

-- Goods the off-map trader buys at a trade cache: item uniqueID -> tokens per trade unit,
-- paid out of the physical `token` items inside that cache's inventory. Priced goods sit at
-- or below the depot's post-levy export payout (floor(ITEM.price x (1 - depotLevy))) so
-- selling to the cache never beats shipping through the depot, and sold goods leave the map.
PLUGIN.traderBuy = {
	metal_scrap = 2,
	wooden_scrap = 2,
	plastic_scrap = 2,
	coal_ore = 2,
	copper_ore = 2,
	iron_ore = 2,
	tin_ore = 2,
	gold_ore = 6,
	supplements = 4,
	water = 2,
	box_of_gears = 7,
	box_of_screws = 5,
	box_of_springs = 6,
	junk_weapon_components = 14,
	pipe = 5,
	cable_spool = 6,
	duct_tape = 3,
	large_gear = 11,
	kevlar_roll = 17,
	string_spool = 3
}

-- Goods the off-map trader sells at a trade cache: item uniqueID -> tokens per trade unit,
-- each above the item's ITEM.price so the cache never undercuts Business or invites depot
-- arbitrage. Paid tokens move physically into that cache's inventory.
PLUGIN.traderSell = {
	box_of_gears = 15,
	box_of_screws = 10,
	box_of_springs = 13,
	junk_weapon_components = 32,
	pipe = 10,
	cable_spool = 13,
	duct_tape = 8,
	large_gear = 25,
	kevlar_roll = 38,
	string_spool = 7,
	blowtorch = 50,
	crowbar = 40,
	bandage = 22,
	health_vial = 50
}

ix.config.Add("cityPayFromSafe", true,
	"Pay faction salaries out of the nearest stocked city safe instead of granting tokens from nowhere.", nil, {
	category = "economy"
})

ix.config.Add("depotInterval", 1800,
	"Seconds between depot departures: sealed crates near a pad ship out and paid imports arrive.", nil, {
	data = {min = 60, max = 86400},
	category = "economy"
})

ix.config.Add("depotLevy", 0.3,
	"The share of a shipped crate's value that is burned at departure; the rest arrives as tokens in a city safe.", nil, {
	data = {min = 0, max = 0.95, decimals = 2},
	category = "economy"
})

ix.config.Add("depotImportMarkup", 1.5,
	"An import order costs this many times its goods' base price, paid in tokens from the nearest stocked city safe.", nil, {
	data = {min = 0.1, max = 10, decimals = 2},
	category = "economy"
})

ix.config.Add("traderFundsSeed", 2000,
	"Physical tokens placed into a newly spawned trade cache's inventory.", nil, {
	data = {min = 0, max = 1000000},
	category = "economy"
})

-- The safe is a Helix container (helix/plugins/containers): registering its model gives its inventory
-- a type, a name and a description. It also means a prop of this model becomes an ordinary
-- ix_container anyone can open; only the ix_city_safe entity is Combine-only and pays salaries.
if (ix.container and ix.container.Register) then
	ix.container.Register(PLUGIN.safeModel, {
		name = "City Safe",
		description = "A heavy strongbox. The city's tokens sit in here, or nowhere.",
		width = PLUGIN.safeWidth,
		height = PLUGIN.safeHeight
	})
end

ix.util.Include("sv_hooks.lua")
ix.util.Include("sv_ration.lua")
ix.util.Include("sv_depot.lua")
ix.util.Include("sv_trader.lua")
ix.util.Include("sv_stores.lua")
ix.util.Include("cl_terminal.lua")

-- Physical money. The character metatable is ix.meta.character; RegisterVar("money") generated its
-- GetMoney (shared) and SetMoney (server), and sh_currency.lua defined HasMoney, GiveMoney and
-- TakeMoney over them. The originals are kept on the metatable for legacy-var access (migration and
-- characters whose inventory is not loaded), the same way vendorpanel keeps a vendor's stock methods
-- on its ENT.
local CHAR = ix.meta.character

if (!CHAR.ixLegacyGetMoney) then
	CHAR.ixLegacyGetMoney = CHAR.GetMoney

	if (SERVER) then
		CHAR.ixLegacySetMoney = CHAR.SetMoney
	end

	-- Tokens held. On the client only the local player's inventory is replicated, so another
	-- character reads as the legacy var (which is local to its owner, i.e. 0): the only client
	-- readers (business, vendor and vendorpanel panels, the datapad, the information tab, storage)
	-- all read LocalPlayer's own character.
	function CHAR:GetMoney(default)
		if (CLIENT) then
			local client = LocalPlayer()

			if (!IsValid(client) or self:GetPlayer() != client) then
				return CHAR.ixLegacyGetMoney(self, default)
			end
		end

		local inventory = self:GetInventory()

		if (inventory and ix.stack) then
			return math.floor(ix.stack.Count(inventory, "token"))
		end

		return CHAR.ixLegacyGetMoney(self, default)
	end

	if (SERVER) then
		-- Stores an amount in the legacy var for a character with no loaded inventory, marked
		-- unmigrated so CharacterLoaded converts it when the inventory exists.
		local function StoreLegacy(character, amount)
			CHAR.ixLegacySetMoney(character, amount)

			if (amount > 0) then
				character:SetData("tokensMigrated", false)
			end
		end

		function CHAR:GiveMoney(amount, bNoLog)
			amount = math.floor(math.abs(tonumber(amount) or 0))

			-- A salary already moved out of a safe by GetSalaryAmount (sv_hooks.lua): Helix's
			-- timer calls GiveMoney right after, in the same stack, and granting again would mint.
			if (self.ixCitySalaryPaid != nil and amount == self.ixCitySalaryPaid) then
				self.ixCitySalaryPaid = nil

				if (!bNoLog) then
					ix.log.Add(self:GetPlayer(), "money", amount)
				end

				return true
			end

			if (!bNoLog) then
				ix.log.Add(self:GetPlayer(), "money", amount)
			end

			if (amount <= 0) then
				return true
			end

			local inventory = self:GetInventory()

			if (!inventory) then
				StoreLegacy(self, CHAR.ixLegacyGetMoney(self) + amount)
				return true
			end

			local client = self:GetPlayer()

			-- Tokens are one merging stack, so this only drops when there is no token stack and
			-- no free slot at all.
			if (IsValid(client)) then
				ix.stack.GiveOrDrop(client, "token", amount)
			else
				local bSuccess, leftover = ix.stack.Give(inventory, "token", amount)

				if (!bSuccess and leftover and leftover > 0) then
					StoreLegacy(self, CHAR.ixLegacyGetMoney(self) + leftover)
				end
			end

			return true
		end

		function CHAR:TakeMoney(amount, bNoLog)
			amount = math.floor(math.abs(tonumber(amount) or 0))

			-- Physical truth: only what is held can be taken. Stock Helix subtracted into a
			-- negative balance; no in-repo caller relies on that (they check HasMoney first).
			local taken = math.min(amount, self:GetMoney())

			if (!bNoLog) then
				ix.log.Add(self:GetPlayer(), "money", -taken)
			end

			if (taken > 0) then
				local inventory = self:GetInventory()

				if (inventory) then
					ix.stack.Take(inventory, "token", taken)
				else
					CHAR.ixLegacySetMoney(self, math.max(CHAR.ixLegacyGetMoney(self) - taken, 0))
				end
			end

			return true
		end

		function CHAR:SetMoney(amount)
			local target = math.max(math.floor(tonumber(amount) or 0), 0)
			local inventory = self:GetInventory()

			if (!inventory) then
				StoreLegacy(self, target)
				return
			end

			local held = math.floor(ix.stack.Count(inventory, "token"))

			if (target > held) then
				local client = self:GetPlayer()

				if (IsValid(client)) then
					ix.stack.GiveOrDrop(client, "token", target - held)
				else
					ix.stack.Give(inventory, "token", target - held)
				end
			elseif (target < held) then
				ix.stack.Take(inventory, "token", held - target)
			end
		end
	end
end
