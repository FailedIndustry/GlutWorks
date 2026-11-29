
AddCSLuaFile()

ENT.Type = "anim"
ENT.PrintName = "Forcefield"
ENT.Category = "HL2 RP"
ENT.Spawnable = true
ENT.AdminOnly = true
ENT.RenderGroup = RENDERGROUP_BOTH
ENT.PhysgunDisabled = true
ENT.bNoPersist = true

function ENT:SetupDataTables()
	self:NetworkVar("Int", 0, "Mode")
	self:NetworkVar("Entity", 0, "Dummy")

	if (SERVER) then
		self:NetworkVarNotify("Mode", self.OnModeChanged)
	end
end

local MODE_ALLOW_ALL = 1

-- What each mode lets through, as the clearance a live card carried needs (none: nothing stops anyone);
-- what the field says when it's set; and what the audit log keeps: the action, short enough for the log's
-- list to show which mode was set, and the whole of it for the event's page.
local MODES = {
	{nil, "Off.", "field off", "FIELD PASSES ANYONE"},
	{"CITIZEN", "Only allow a live card.", "field cards", "FIELD PASSES ANY LIVE CARD"},
	{"UNIT", "Only allow unit cards.", "field units", "FIELD PASSES UNIT CARDS"}
}

-- The clearance a mode needs, or nil when it lets anyone through. Without the network it lets no one.
local function Required(mode)
	local level = MODES[mode] and MODES[mode][1]

	if (level) then
		return ix.network and ix.network[level] or math.huge
	end
end

-- The fence's posts, which the wall's line passes by: the client traces it once the posts stand and the
-- server before, so seeing them would end the client's wall short of the server's.
local POSTS = {
	["models/props_combine/combine_fence01a.mdl"] = true,
	["models/props_combine/combine_fence01b.mdl"] = true
}

-- The field's collision: a thin wall from its post to the far one, the same on the server and the client,
-- so a client predicts what the server decides.
function ENT:Wall()
	local trace = util.TraceLine({
		start = self:GetPos() + self:GetRight() * -16,
		endpos = self:GetPos() + self:GetRight() * -480,
		filter = function(entity)
			return !POSTS[entity:GetModel() or ""]
		end
	})
	local far = self:WorldToLocal(trace.HitPos)

	return {
		{pos = Vector(0, 0, -25)},
		{pos = Vector(0, 0, 150)},
		{pos = far + Vector(0, 0, 150)},
		{pos = far + Vector(0, 0, 150)},
		{pos = far - Vector(0, 0, 25)},
		{pos = Vector(0, 0, -25)}
	}, trace.HitPos
end

if (SERVER) then
	-- The posts' lights follow the mode wherever it's set (its reader, the save loaded, staff): dark while the
	-- field is off.
	function ENT:OnModeChanged(name, old, mode)
		local skin = mode == MODE_ALLOW_ALL and 1 or 0

		self:SetSkin(skin)

		if (IsValid(self.dummy)) then
			self.dummy:SetSkin(skin)
		end
	end

	function ENT:SpawnFunction(client, trace)
		local angles = (client:GetPos() - trace.HitPos):Angle()
		angles.p = 0
		angles.r = 0
		angles:RotateAroundAxis(angles:Up(), 270)

		local entity = ents.Create("ix_forcefield")
		entity:SetPos(trace.HitPos + Vector(0, 0, 40))
		entity:SetAngles(angles:SnapTo("y", 90))
		entity:Spawn()
		entity:Activate()

		Schema:SaveForceFields()
		return entity
	end

	function ENT:Initialize()
		self:SetModel("models/props_combine/combine_fence01b.mdl")
		self:SetSolid(SOLID_VPHYSICS)
		self:SetUseType(SIMPLE_USE)
		self:PhysicsInit(SOLID_VPHYSICS)

		local verts, farPos = self:Wall()

		self.dummy = ents.Create("prop_physics")
		self.dummy:SetModel("models/props_combine/combine_fence01a.mdl")
		self.dummy:SetPos(farPos)
		self.dummy:SetAngles(self:GetAngles())
		self.dummy:Spawn()
		self.dummy.PhysgunDisabled = true
		self:DeleteOnRemove(self.dummy)

		self:PhysicsFromMesh(verts)

		-- the wall takes the place of the post's own shape; the post, with the reader on it, stands apart
		-- (ix_forcefield_post)
		self.post = ents.Create("ix_forcefield_post")
		self.post:SetPos(self:GetPos())
		self.post:SetAngles(self:GetAngles())
		self.post.field = self
		self.post:Spawn()
		self:DeleteOnRemove(self.post)

		local physObj = self:GetPhysicsObject()

		if (IsValid(physObj)) then
			physObj:EnableMotion(false)
			physObj:Sleep()
		end

		self:SetCustomCollisionCheck(true)
		self:EnableCustomCollisions(true)
		self:SetDummy(self.dummy)

		physObj = self.dummy:GetPhysicsObject()

		if (IsValid(physObj)) then
			physObj:EnableMotion(false)
			physObj:Sleep()
		end

		self:SetMoveType(MOVETYPE_NOCLIP)
		self:SetMoveType(MOVETYPE_PUSH)
		self:MakePhysicsObjectAShadow()
		self:SetMode(MODE_ALLOW_ALL)
	end

	function ENT:StartTouch(entity)
		if (entity:IsPlayer()) then
			self:Present(entity)
		end

		if (!self.buzzer) then
			self.buzzer = CreateSound(entity, "ambient/machines/combine_shield_touch_loop1.wav")
			self.buzzer:Play()
			self.buzzer:ChangeVolume(0.8, 0)
		else
			self.buzzer:ChangeVolume(0.8, 0.5)
			self.buzzer:Play()
		end

		self.entities = (self.entities or 0) + 1
	end

	function ENT:EndTouch(entity)
		self.entities = math.max((self.entities or 0) - 1, 0)

		if (self.buzzer and self.entities == 0) then
			self.buzzer:FadeOut(0.5)
		end
	end

	function ENT:OnRemove()
		if (self.buzzer) then
			self.buzzer:Stop()
			self.buzzer = nil
		end

		if (!ix.shuttingDown and !self.ixIsSafe and !Schema.bCleaningUp) then
			Schema:SaveForceFields()
		end
	end

	-- Leaning on the field shows it your cards: a revoked or held one that would have let you through is
	-- reported, then not again for a minute for that person at that field (leaning on it otherwise reports
	-- nothing, so holds nothing back).
	function ENT:Present(client)
		local network = ix.network
		local required = Required(self:GetMode())

		if (!network or !required) then
			return
		end

		self.presented = self.presented or {}

		if ((self.presented[client] or 0) > CurTime()) then
			return
		end

		local _, _, why = network.ReaderCheck(client, required, network.Node(self, "F"))

		if (why == "dead") then
			self.presented[client] = CurTime() + 60
		end
	end

	-- Its mode is set at its reader, by a card from unit clearance up, and the audit log keeps who set it.
	function ENT:Use(activator)
		if ((self.nextUse or 0) < CurTime()) then
			self.nextUse = CurTime() + 1.5
		else
			return
		end

		local network = ix.network
		local node = network and network.Node(self, "F")
		local bRead, held = false

		if (network) then
			bRead, held = network.ReaderCheck(activator, network.barrierClearance, node)
		end

		if (bRead) then
			self:SetMode(self:GetMode() % #MODES + 1)

			if (self:GetMode() == MODE_ALLOW_ALL) then
				self:EmitSound("npc/turret_floor/die.wav")
			end

			self:EmitSound("buttons/combine_button5.wav", 140, 100 + (self:GetMode() - 1) * 15)
			activator:ChatPrint("Changed barrier mode to: "..MODES[self:GetMode()][2])

			network.Audit({record = held.record, card = held.card.serial, node = node}, MODES[self:GetMode()][3],
				nil, MODES[self:GetMode()][4])
			Schema:SaveForceFields()
		else
			self:EmitSound("buttons/combine_button3.wav")
		end
	end

else
	local SHIELD_MATERIAL = ix.util.GetMaterial("effects/combineshield/comshieldwall3")

	function ENT:Initialize()
		self:PhysicsFromMesh((self:Wall()))
		self:SetCustomCollisionCheck(true)
		self:EnableCustomCollisions(true)

		local physObj = self:GetPhysicsObject()

		if (IsValid(physObj)) then
			physObj:EnableMotion(false)
		end
	end

	function ENT:Draw()
		self:DrawModel()

		if (self:GetMode() == 1) then
			return
		end

		local angles = self:GetAngles()
		local matrix = Matrix()
		matrix:Translate(self:GetPos() + self:GetUp() * -40)
		matrix:Rotate(angles)

		render.SetMaterial(SHIELD_MATERIAL)

		local dummy = self:GetDummy()

		if (IsValid(dummy)) then
			local vertex = self:WorldToLocal(dummy:GetPos())
			self:SetRenderBounds(vector_origin, vertex + self:GetUp() * 150)

			cam.PushModelMatrix(matrix)
				self:DrawShield(vertex)
			cam.PopModelMatrix()

			matrix:Translate(vertex)
			matrix:Rotate(Angle(0, 180, 0))

			cam.PushModelMatrix(matrix)
				self:DrawShield(vertex)
			cam.PopModelMatrix()
		end
	end

	function ENT:DrawShield(vertex)
		mesh.Begin(MATERIAL_QUADS, 1)
			mesh.Position(vector_origin)
			mesh.TexCoord(0, 0, 0)
			mesh.AdvanceVertex()

			mesh.Position(self:GetUp() * 190)
			mesh.TexCoord(0, 0, 3)
			mesh.AdvanceVertex()

			mesh.Position(vertex + self:GetUp() * 190)
			mesh.TexCoord(0, 3, 3)
			mesh.AdvanceVertex()

			mesh.Position(vertex)
			mesh.TexCoord(0, 3, 0)
			mesh.AdvanceVertex()
		mesh.End()
	end
end

-- Whether a field stops someone, decided alike on the server and on their own client (which predicts its
-- own movement): the server reads their pockets, and tells them the highest clearance they carry.
hook.Add("ShouldCollide", "ix_forcefields", function(a, b)
	local client
	local entity

	if (a:IsPlayer()) then
		client = a
		entity = b
	elseif (b:IsPlayer()) then
		client = b
		entity = a
	end

	if (IsValid(entity) and entity:GetClass() == "ix_forcefield") then
		if (IsValid(client)) then
			if (CLIENT and client != LocalPlayer()) then
				return
			end

			local required = Required(entity:GetMode() or 1)

			if (!required) then
				return false
			end

			local carried

			if (SERVER) then
				carried = ix.network and ix.network.CarriedClearance(client) or 0
			else
				carried = client:GetLocalVar("netCarried", 0)
			end

			return carried < required
		else
			return entity:GetMode() != 4
		end
	end
end)
