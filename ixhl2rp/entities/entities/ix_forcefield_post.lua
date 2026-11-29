
AddCSLuaFile()

-- A forcefield's post, as something solid: the field's own entity carries the shield's collision, which lets
-- through whoever the field passes, a press aimed at it included, so the reader on the post would be out of
-- reach of the very people who may work it. This stands unseen in the post's place (the field draws the
-- post), solid for everyone, and a press on it works its field. The field makes and removes it.
ENT.Type = "anim"
ENT.PrintName = "Forcefield post"
ENT.Spawnable = false
ENT.PhysgunDisabled = true
ENT.bNoPersist = true

if (SERVER) then
	function ENT:Initialize()
		self:SetModel("models/props_combine/combine_fence01b.mdl")
		self:SetUseType(SIMPLE_USE)
		self:PhysicsInit(SOLID_VPHYSICS)
		self:SetNoDraw(true)
		self:DrawShadow(false)

		local physObj = self:GetPhysicsObject()

		if (IsValid(physObj)) then
			physObj:EnableMotion(false)
		end
	end

	function ENT:Use(activator, caller)
		if (IsValid(self.field)) then
			self.field:Use(activator, caller)
		end
	end
end
