AddCSLuaFile()

-- A shipping crate: a Helix container (its inventory and storage UI) that anyone can stock
-- while it stands open, then seal for shipment from its interaction options (cityeconomy
-- cl_terminal.lua offers the choice, sv_depot.lua validates and seals). Sealed, its inventory
-- is locked -- no opening, no taking -- and it reads as sealed, until a depot departure within
-- reach ships it. Staff place crates from the spawn menu, and paid imports arrive as sealed
-- ones on a depot pad. The cityeconomy plugin saves them, so bNoPersist keeps Helix
-- persistence from saving a second copy.
ENT.Type = "anim"
ENT.Base = "gr_container"
ENT.PrintName = "Shipping Crate"
ENT.Category = "Helix"
ENT.Spawnable = true
ENT.AdminOnly = true
ENT.bNoPersist = true

function ENT:SetupDataTables()
	self:NetworkVar("Int", 0, "ID")
	self:NetworkVar("Bool", 0, "Locked")
	self:NetworkVar("String", 0, "DisplayName")
	self:NetworkVar("Bool", 1, "Sealed")
	self:NetworkVar("Bool", 2, "Inbound")
end

if (SERVER) then
	-- The wooden crate Helix containers register (4x4); repeated because entity files cannot
	-- see the plugin file.
	local CRATE_MODEL = "models/props_junk/wood_crate001a.mdl"

	function ENT:Initialize()
		local model = self:GetModel()

		if (!model or !ix.container.stored[model:lower()]) then
			self:SetModel(CRATE_MODEL)
			model = CRATE_MODEL
		end

		self:PhysicsInit(SOLID_VPHYSICS)
		self:SetSolid(SOLID_VPHYSICS)
		self:SetUseType(SIMPLE_USE)
		self.receivers = {}

		local definition = ix.container.stored[model:lower()]

		if (definition) then
			self:SetDisplayName("Shipping Crate")
		end

		local physObj = self:GetPhysicsObject()

		if (IsValid(physObj)) then
			physObj:EnableMotion(true)
			physObj:Wake()
		end

		-- A crate restored by the plugin's LoadData gets its old inventory back instead.
		if (!self.grRestoring) then
			ix.inventory.New(0, "container:" .. model:lower(), function(inventory)
				inventory.vars.isBag = true
				inventory.vars.isContainer = true
				inventory.vars.isShippingCrate = true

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

	-- An arriving import's goods (grPendingContents) go in the moment the crate has an
	-- inventory, whichever way it arrived (sv_depot.lua).
	function ENT:SetInventory(inventory)
		if (inventory) then
			self:SetID(inventory:GetID())
		end

		local plugin = ix.plugin.list.cityeconomy

		if (plugin and self.grPendingContents) then
			plugin:FillArrivalCrate(self)
		end
	end

	function ENT:Use(activator)
		if (!IsValid(activator) or !activator:IsPlayer() or (activator.ixNextOpen or 0) >= CurTime()) then
			return
		end

		activator.ixNextOpen = CurTime() + 1

		if (self:GetSealed() or !activator:GetCharacter()) then
			self:EmitSound("doors/default_locked.wav")
			return
		end

		if (self:GetInventory()) then
			self:OpenInventory(activator)
		end
	end

	-- The "Seal Crate" and "Unseal Crate" interaction options. ix.menu has already checked the
	-- player is alive, has a character and is within its reach; SealCrate and UnsealCrate
	-- validate the rest and apply them.
	function ENT:OnOptionSelected(client, option, data)
		if (!istable(data)) then
			return
		end

		local plugin = ix.plugin.list.cityeconomy

		if (!plugin) then
			return
		end

		if (data.action == "seal") then
			plugin:SealCrate(client, self)
		elseif (data.action == "unseal") then
			plugin:UnsealCrate(client, self)
		end
	end

	-- Like the city safe's: the container's inventory rows go with it (never the world
	-- inventory, ID 0), except for a shipped crate, whose contents left with it and whose
	-- rows the departure already cleared. The plugin re-saves what remains on the map.
	function ENT:OnRemove()
		local index = self:GetID()

		if (!ix.shuttingDown and !self.ixIsSafe and !self.grExported and ix.entityDataLoaded and index and index > 0) then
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
		name:SetText("Shipping Crate")
		name:SizeToContents()

		local description = tooltip:AddRow("description")
		if (self:GetSealed() and self:GetInbound()) then
			description:SetText("Arrived from the depot. Unseal it to take the goods out.")
		elseif (self:GetSealed()) then
			description:SetText("Sealed for shipment. Haul it to a depot pad before departure, or unseal it to reopen.")
		else
			description:SetText("A wooden crate for shipping goods out of the city. Stock it, then seal it.")
		end
		description:SizeToContents()
	end
end
