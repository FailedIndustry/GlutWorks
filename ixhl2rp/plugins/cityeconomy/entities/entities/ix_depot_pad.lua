AddCSLuaFile()

-- The depot pad: a flat pallet staff place where sealed shipping crates gather to leave the
-- city and imported crates arrive (cityeconomy sv_depot.lua runs the schedule). It draws
-- nothing over itself -- no floating text, no screen; an operator using it gets the import
-- list on ix.worldui beside it. The cityeconomy plugin saves pads (with their next departure
-- and paid import queue), so bNoPersist keeps Helix persistence from saving a second copy.
ENT.Type = "anim"
ENT.PrintName = "Depot Pad"
ENT.Category = "Helix"
ENT.Spawnable = true
ENT.AdminOnly = true
ENT.bNoPersist = true

if (SERVER) then
	function ENT:Initialize()
		self:SetModel("models/props_junk/wood_pallet001a.mdl")
		self:PhysicsInit(SOLID_VPHYSICS)
		self:SetSolid(SOLID_VPHYSICS)
		self:SetMoveType(MOVETYPE_VPHYSICS)
		self:SetUseType(SIMPLE_USE)
		self:DrawShadow(false)

		local physObj = self:GetPhysicsObject()

		if (IsValid(physObj)) then
			physObj:EnableMotion(false)
			physObj:Sleep()
		end

		self.ixImportQueue = self.ixImportQueue or {}

		if (!self.ixNextDeparture) then
			self.ixNextDeparture = os.time() + math.max(math.floor(tonumber(ix.config.Get("depotInterval", 1800)) or 1800), 1)
		end

		local plugin = ix.plugin.list.cityeconomy

		if (plugin and !self.ixRestoring) then
			plugin:QueueSave()
		end
	end

	function ENT:Use(activator)
		if (!IsValid(activator) or !activator:IsPlayer() or (activator.ixNextOpen or 0) >= CurTime()) then
			return
		end

		activator.ixNextOpen = CurTime() + 1

		local plugin = ix.plugin.list.cityeconomy

		if (!plugin or !plugin:OpenDepot(activator, self)) then
			self:EmitSound("doors/default_locked.wav")
		end
	end

	function ENT:OnRemove()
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
		name:SetText("Depot Pad")
		name:SizeToContents()

		local description = tooltip:AddRow("description")
		description:SetText("A loading pallet. Sealed crates left here ship out of the city, and imports arrive here.")
		description:SizeToContents()
	end

	-- Tapping Use asks the server for the import list, the way a bench's tap asks what can be made at it. The
	-- pad reads a card on the server (the datanet), so the tap is offered to anyone carrying one.
	function ENT:GetInteractionTap(client)
		local character = client:GetCharacter()
		local inventory = character and character:GetInventory()

		if (client:IsCombine() or client:Team() == FACTION_ADMIN or (ix.datanet and inventory
			and (inventory:HasItem("dnet_card") or inventory:HasItem("cid")))) then
			return "Imports", function()
				netstream.Start("ixDepotRequest", self)
			end
		end
	end

	function ENT:Draw()
		self:DrawModel()
	end
end
