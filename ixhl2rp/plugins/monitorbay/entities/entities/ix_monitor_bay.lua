AddCSLuaFile()

-- Overwatch's watch post (plugins/monitorbay): the Combine monitor bay, its tubes drawn on its glass.
ENT.Type = "anim"
ENT.PrintName = "Monitor Bay"
ENT.Category = "HL2 RP"
ENT.Spawnable = true
ENT.AdminOnly = true
ENT.RenderGroup = RENDERGROUP_BOTH
ENT.bNoPersist = true

ENT.model = "models/props_combine/combine_monitorbay.mdl"

if (SERVER) then
	function ENT:SpawnFunction(client, trace, class)
		local entity = ents.Create(class)

		entity:SetPos(trace.HitPos)
		entity:SetAngles(Angle(0, (client:GetPos() - trace.HitPos):Angle().y, 0))
		entity:Spawn()
		entity:SetPos(trace.HitPos + Vector(0, 0, -entity:OBBMins().z))

		local plugin = ix.plugin.list.monitorbay

		if (plugin) then
			plugin:SaveBays()
		end

		return entity
	end

	function ENT:Initialize()
		self:SetModel(self.model)
		self:PhysicsInit(SOLID_VPHYSICS)
		self:SetSolid(SOLID_VPHYSICS)

		local physics = self:GetPhysicsObject()

		if (IsValid(physics)) then
			physics:EnableMotion(false)
		end
	end

	function ENT:OnRemove()
		if (ix.shuttingDown or Schema.bCleaningUp) then
			return
		end

		-- saved once it's gone from the list
		timer.Simple(0, function()
			local plugin = ix.plugin.list.monitorbay

			if (plugin) then
				plugin:SaveBays()
			end
		end)
	end
else
	-- the model lit by its big tube as well as the world (the tube lights nothing else)
	function ENT:Draw()
		ix.monitorBay.DrawModel(self)
	end

	-- the tubes are drawn with the translucent pass, over the model's own glass
	function ENT:DrawTranslucent()
		ix.monitorBay.Draw(self)
	end
end
