AddCSLuaFile()

-- The base of the devices this plugin brings. What makes an entity a device is its kind (sh_kinds.lua); this base
-- only gives them a frozen body, a saved state and a screen when their kind has one.
ENT.Type = "anim"
ENT.PrintName = "Datanet Device"
ENT.Author = "GlutWorks"
ENT.Category = "Datanet"
ENT.Spawnable = false
ENT.AdminOnly = true
ENT.bNoPersist = true
ENT.bInteractive = true
ENT.RenderGroup = RENDERGROUP_BOTH
ENT.model = "models/props_lab/powerbox02d.mdl"

if (SERVER) then
	function ENT:SpawnFunction(client, trace, class)
		local entity = ents.Create(class)
		local spec = ix.datanet.kinds[class]

		if (spec and spec.mount == "wall") then
			entity:SetAngles(trace.HitNormal:Angle())
		else
			entity:SetAngles(Angle(0, (client:GetPos() - trace.HitPos):Angle().y, 0))
		end

		entity:SetPos(trace.HitPos)
		entity:Spawn()
		entity:Activate()

		local mins = entity:OBBMins()

		if (spec and spec.mount == "wall") then
			entity:SetPos(trace.HitPos + trace.HitNormal * -mins.x)
		else
			entity:SetPos(trace.HitPos + Vector(0, 0, -mins.z))
		end

		return entity
	end

	function ENT:Initialize()
		self:SetModel(self.model)

		if (self.tint) then
			self:SetColor(self.tint)
		end

		self:PhysicsInit(SOLID_VPHYSICS)
		self:SetSolid(SOLID_VPHYSICS)
		self:SetUseType(SIMPLE_USE)

		local physics = self:GetPhysicsObject()

		if (IsValid(physics)) then
			physics:EnableMotion(false)
		end

		ix.datanet.Adopt(self, self.ixDnetState)
		self.ixDnetState = nil
	end

	function ENT:Use(activator)
		local spec = ix.datanet.KindOf(self)

		if (spec and spec.screen and IsValid(activator) and activator:IsPlayer()) then
			ix.datanet.Operate(self, activator)
		end
	end

	-- the options it offers are taken by the datanet's PlayerInteractEntity
	function ENT:OnOptionSelected(client, option, data)
	end
else
	ENT.PopulateEntityInfo = true

	function ENT:OnPopulateEntityInfo(tooltip)
		ix.datanet.PopulateDeviceInfo(self, tooltip)
	end

	function ENT:Draw()
		self:DrawModel()
	end

	-- the screen is drawn with the translucent pass, over the model's own display
	function ENT:DrawTranslucent()
		local spec = ix.datanet.KindOf(self)

		if (spec and spec.screen and ix.datanet.DrawScreen) then
			ix.datanet.DrawScreen(self)
		end
	end
end
