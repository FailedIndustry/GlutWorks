AddCSLuaFile()

-- The city safe: a Helix container (helix/plugins/containers' ix_container, its inventory, storage
-- UI and container money included) that only Combine characters can open. The city's token reserve
-- is the token items in its inventory; salaries move them out (cityeconomy/sv_hooks.lua). Staff
-- place it from the spawn menu and the cityeconomy plugin saves it, so bNoPersist keeps Helix
-- persistence from saving a second copy.
ENT.Type = "anim"
ENT.Base = "ix_container"
ENT.PrintName = "City Safe"
ENT.Category = "Helix"
ENT.Spawnable = true
ENT.AdminOnly = true
ENT.bNoPersist = true

if (SERVER) then
	-- The model the cityeconomy plugin registers as a container; repeated because entity files
	-- cannot see the plugin file.
	local SAFE_MODEL = "models/props_junk/wood_crate002a.mdl"

	function ENT:Initialize()
		local model = self:GetModel()

		-- Spawned bare (the spawn menu) a safe has no model yet, or the error model; anything that
		-- is not a registered container model becomes the safe model, whose container definition
		-- OpenInventory reads. A restored safe keeps the model it was saved with.
		if (!model or !ix.container.stored[model:lower()]) then
			self:SetModel(SAFE_MODEL)
			model = SAFE_MODEL
		end

		self:PhysicsInit(SOLID_VPHYSICS)
		self:SetSolid(SOLID_VPHYSICS)
		self:SetUseType(SIMPLE_USE)
		self.receivers = {}

		local definition = ix.container.stored[model:lower()]

		if (definition) then
			self:SetDisplayName(definition.name)
		end

		local physObj = self:GetPhysicsObject()

		if (IsValid(physObj)) then
			physObj:EnableMotion(true)
			physObj:Wake()
		end

		-- A safe restored by the plugin's LoadData gets its old inventory back instead.
		if (!self.ixRestoring) then
			ix.inventory.New(0, "container:" .. model:lower(), function(inventory)
				inventory.vars.isBag = true
				inventory.vars.isContainer = true
				inventory.vars.isCitySafe = true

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

	function ENT:Use(activator)
		if (!IsValid(activator) or !activator:IsPlayer() or (activator.ixNextOpen or 0) >= CurTime()) then
			return
		end

		activator.ixNextOpen = CurTime() + 1

		local plugin = ix.plugin.list.cityeconomy

		-- Server-side, before any storage context exists: whoever the safe refuses never becomes a
		-- receiver, which is what every later item and money move checks (ix.storage.CanAccess).
		if (!plugin or !plugin:CanOpenSafe(activator, self)) then
			self:EmitSound("doors/default_locked.wav")
			return
		end

		if (self:GetInventory()) then
			self:OpenInventory(activator)
		end
	end

	-- Like ix_container's, with containerguard's ID 0 guard (a safe whose inventory never loaded
	-- reports the world inventory's ID and must not delete it), plus the plugin's own save.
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
end
