AddCSLuaFile()

-- An off-map trader's drop cache: a Helix container holding the physical `token` items that
-- back trades here (there is no global ledger pool). Tapping Use opens the worldui trade panel
-- beside it (cityeconomy/cl_terminal.lua); all trades move physical tokens into or out of this
-- cache's inventory server-side (sv_trader.lua). Staff place caches from the spawn menu and
-- cityeconomy saves them, so bNoPersist keeps Helix persistence from saving a second copy.
ENT.Type = "anim"
ENT.Base = "ix_container"
ENT.PrintName = "Trade Cache"
ENT.Category = "Helix"
ENT.Spawnable = true
ENT.AdminOnly = true
ENT.bNoPersist = true

if (SERVER) then
	-- The HL2 item crate Helix containers register (5x3); repeated because entity files cannot
	-- see the plugin file.
	local CACHE_MODEL = "models/items/item_item_crate.mdl"

	function ENT:SpawnFunction(client, trace, className)
		local entity = ents.Create(className)
		entity:SetAngles(Angle(0, client:EyeAngles().y + 180, 0))
		entity:SetPos(trace.HitPos)
		entity:Spawn()
		entity:Activate()
		entity:SetPos(trace.HitPos - Vector(0, 0, entity:OBBMins().z))

		local plugin = ix.plugin.list.cityeconomy

		if (plugin) then
			plugin:QueueSave()
		end

		return entity
	end

	function ENT:Initialize()
		local model = self:GetModel()

		if (!model or !ix.container.stored[model:lower()]) then
			self:SetModel(CACHE_MODEL)
			model = CACHE_MODEL
		end

		self:PhysicsInit(SOLID_VPHYSICS)
		self:SetSolid(SOLID_VPHYSICS)
		self:SetUseType(SIMPLE_USE)
		self.receivers = {}
		self:SetDisplayName("Trade Cache")

		local physObj = self:GetPhysicsObject()

		if (IsValid(physObj)) then
			physObj:EnableMotion(false)
			physObj:Sleep()
		end

		-- A cache restored by LoadData keeps its saved token inventory; a newly placed cache
		-- receives a one-time physical seed from traderFundsSeed when its inventory attaches.
		if (!self.ixRestoring) then
			if (self.ixNeedsSeed == nil) then
				self.ixNeedsSeed = true
			end

			ix.inventory.New(0, "container:" .. model:lower(), function(inventory)
				inventory.vars.isBag = true
				inventory.vars.isContainer = true
				inventory.vars.isTradeCache = true

				if (IsValid(self)) then
					self:SetInventory(inventory)

					local plugin = ix.plugin.list.cityeconomy

					if (plugin) then
						plugin:QueueSave()
					end
				end
			end)
		end
	end

	function ENT:SetInventory(inventory)
		if (inventory) then
			self:SetID(inventory:GetID())
		end

		local plugin = ix.plugin.list.cityeconomy

		if (plugin and self.ixNeedsSeed) then
			plugin:SeedCache(self)
		end
	end

	-- World furniture; it cannot be destroyed.
	function ENT:OnTakeDamage()
	end

	function ENT:Use(activator)
		if (!IsValid(activator) or !activator:IsPlayer() or (activator.ixNextOpen or 0) >= CurTime()) then
			return
		end

		activator.ixNextOpen = CurTime() + 0.5

		local plugin = ix.plugin.list.cityeconomy

		if (plugin) then
			plugin:OpenCache(activator, self)
		end
	end

	-- Staff-only held-Use option to open the cache's physical token inventory directly.
	function ENT:OnOptionSelected(client, option, data)
		if (!istable(data) or data.action != "stock") then
			return
		end

		local plugin = ix.plugin.list.cityeconomy

		if (plugin) then
			plugin:OpenCacheStock(client, self)
		end
	end

	-- Same ID > 0 guard as ix_city_safe and ix_shipping_crate.
	function ENT:OnRemove()
		local index = self:GetID()

		if (!ix.shuttingDown and !self.ixIsSafe and ix.entityDataLoaded and index and index > 0) then
			local inventory = ix.item.inventories[index]

			if (inventory) then
				ix.item.inventories[index] = nil

				local query = mysql:Delete("ix_items")
					query:Where("inventory_id", index)
				query:Execute()

				query = mysql:Delete("ix_inventories")
					query:Where("inventory_id", index)
				query:Execute()
			end
		end

		local plugin = ix.plugin.list.cityeconomy

		if (plugin) then
			plugin:QueueSave()
		end
	end
else
	ENT.PopulateEntityInfo = true

	function ENT:OnPopulateEntityInfo(tooltip)
		local name = tooltip:AddRow("name")
		name:SetImportant()
		name:SetText("Trade Cache")
		name:SizeToContents()

		local description = tooltip:AddRow("description")
		description:SetText("A drop cache left by an off-map trader. Sell surplus goods for the tokens inside, or buy parts and tools.")
		description:SizeToContents()
	end

	function ENT:GetInteractionTap(client)
		if (IsValid(client) and client:GetCharacter()) then
			return "Trade", function()
				netstream.Start("ixTraderRequest", self)
			end
		end
	end
end
