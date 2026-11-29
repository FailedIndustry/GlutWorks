AddCSLuaFile()

ENT.Type = "anim"
ENT.PrintName = "Datanet Terminal"
ENT.Author = "GlutWorks"
ENT.Category = "HL2 RP"
ENT.Spawnable = true
ENT.AdminOnly = true
ENT.bInteractive = true
ENT.interactionTap = true

ENT.model = "models/props_combine/combine_interface001.mdl"

if (SERVER) then
	function ENT:SpawnFunction(client, trace)
		local entity = ents.Create("ix_network_terminal")
		local angles = (client:GetPos() - trace.HitPos):Angle()

		entity:SetPos(trace.HitPos)
		entity:SetAngles(Angle(0, angles.y, 0))
		entity:Spawn()
		entity:Activate()

		return entity
	end

	function ENT:Initialize()
		self:SetModel(self.model)
		self:PhysicsInit(SOLID_VPHYSICS)
		self:SetSolid(SOLID_VPHYSICS)
		self:SetUseType(SIMPLE_USE)

		local physics = self:GetPhysicsObject()

		if (IsValid(physics)) then
			physics:EnableMotion(false)
		end
	end

	function ENT:Use(activator)
		if (IsValid(activator) and activator:IsPlayer()) then
			ix.network.Operate(self, activator)
		end
	end
else
	function ENT:Draw()
		self:DrawModel()
	end

	-- The screen is drawn with the translucent pass, over the model's own display.
	function ENT:DrawTranslucent()
		if (ix.network.DrawScreen) then
			ix.network.DrawScreen(self)
		end
	end

	ENT.RenderGroup = RENDERGROUP_BOTH
end
