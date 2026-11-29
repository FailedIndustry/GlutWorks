AddCSLuaFile()

-- A jammer: switched on, it drowns every radio relay within its reach in noise. It links to nothing itself.
ENT.Base = "ix_dnet_device"
ENT.PrintName = "Jammer"
ENT.Category = "Datanet"
ENT.Spawnable = true
ENT.AdminOnly = true
ENT.interactionTap = true
ENT.model = "models/props_lab/reciever01c.mdl"
-- a relay's body with its paint scorched
ENT.tint = Color(150, 110, 100)

if (SERVER) then
	function ENT:Use(activator)
		if (IsValid(activator) and activator:IsPlayer() and (self.ixNextToggle or 0) < CurTime()) then
			self.ixNextToggle = CurTime() + 1
			ix.datanet.ToggleJammer(self, activator)
		end
	end
end
