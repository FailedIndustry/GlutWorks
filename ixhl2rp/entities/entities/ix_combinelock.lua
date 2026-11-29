
AddCSLuaFile()

ENT.Type = "anim"
ENT.PrintName = "Combine Lock"
ENT.Category = "HL2 RP"
ENT.Spawnable = true
ENT.AdminOnly = true
ENT.PhysgunDisable = true
ENT.bNoPersist = true

function ENT:SetupDataTables()
	self:NetworkVar("Bool", 0, "Locked")
	self:NetworkVar("Bool", 1, "DisplayError")

	if (SERVER) then
		self:NetworkVarNotify("Locked", self.OnLockChanged)
	end
end

if (SERVER) then
	function ENT:GetLockPosition(door, normal)
		local index = door:LookupBone("handle")
		local position = door:GetPos()
		normal = normal or door:GetForward():Angle()

		if (index and index >= 1) then
			position = door:GetBonePosition(index)
		end

		position = position + normal:Forward() * 7.2 + normal:Up() * 10 + normal:Right() * 2

		normal:RotateAroundAxis(normal:Up(), 90)
		normal:RotateAroundAxis(normal:Forward(), 180)
		normal:RotateAroundAxis(normal:Right(), 180)

		return position, normal
	end

	function ENT:SetDoor(door, position, angles)
		if (!IsValid(door) or !door:IsDoor()) then
			return
		end

		local doorPartner = door:GetDoorPartner()

		self.door = door
		self.door:DeleteOnRemove(self)
		door.ixLock = self

		if (IsValid(doorPartner)) then
			self.doorPartner = doorPartner
			self.doorPartner:DeleteOnRemove(self)
			doorPartner.ixLock = self
		end

		self:SetPos(position)
		self:SetAngles(angles)
		self:SetParent(door)
	end

	function ENT:SpawnFunction(client, trace)
		local door = trace.Entity

		if (!IsValid(door) or !door:IsDoor() or IsValid(door.ixLock)) then
			return client:NotifyLocalized("dNotValid")
		end

		local normal = client:GetEyeTrace().HitNormal:Angle()
		local position, angles = self:GetLockPosition(door, normal)

		local entity = ents.Create("ix_combinelock")
		entity:SetPos(trace.HitPos)
		entity:Spawn()
		entity:Activate()
		entity:SetDoor(door, position, angles)

		Schema:SaveCombineLocks()
		return entity
	end

	function ENT:Initialize()
		self:SetModel("models/props_combine/combine_lock01.mdl")
		self:SetSolid(SOLID_VPHYSICS)
		self:PhysicsInit(SOLID_VPHYSICS)
		self:SetCollisionGroup(COLLISION_GROUP_WEAPON)
		self:SetUseType(SIMPLE_USE)

		self.nextUseTime = 0
	end

	function ENT:OnRemove()
		if (IsValid(self)) then
			self:SetParent(nil)
		end

		if (IsValid(self.door)) then
			self.door:Fire("unlock")
			self.door.ixLock = nil
		end

		if (IsValid(self.doorPartner)) then
			self.doorPartner:Fire("unlock")
			self.doorPartner.ixLock = nil
		end

		if (!ix.shuttingDown and !Schema.bCleaningUp) then
			Schema:SaveCombineLocks()
		end
	end

	function ENT:OnLockChanged(name, bWasLocked, bLocked)
		if (!IsValid(self.door)) then
			return
		end

		if (bLocked) then
			self:EmitSound("buttons/combine_button2.wav")
			self.door:Fire("lock")
			self.door:Fire("close")

			if (IsValid(self.doorPartner)) then
				self.doorPartner:Fire("lock")
				self.doorPartner:Fire("close")
			end
		else
			self:EmitSound("buttons/combine_button7.wav")
			self.door:Fire("unlock")

			if (IsValid(self.doorPartner)) then
				self.doorPartner:Fire("unlock")
			end
		end
	end

	function ENT:DisplayError()
		self:EmitSound("buttons/combine_button_locked.wav")
		self:SetDisplayError(true)

		timer.Simple(1.2, function()
			if (IsValid(self)) then
				self:SetDisplayError(false)
			end
		end)
	end

	-- The lock's node on the network, named by its door, since the lock moves when the door swings: a map's door
	-- by its map ID, one spawned since by where it stands, its origin being its hinge.
	function ENT:Node()
		if (!IsValid(self.door)) then
			return ix.network.Node(self, "L")
		end

		local id = self.door:MapCreationID()

		return ix.network.Node(self.door, "L", id != -1 and ("door " .. id) or nil)
	end

	--- Whether the reader would take a card the client carries, without telling anyone.
	function ENT:Reads(client)
		local network = ix.network

		return network != nil and (network.ReaderCheck(client, network.barrierClearance, nil, true))
	end

	-- The reader on the lock takes the best live card carried, from unit clearance up, with no PIN: whoever
	-- carries it, a stolen one opens it until it's revoked. A dead card that would have opened it is
	-- reported, and every opening and shutting goes in the audit log.
	function ENT:Toggle(client)
		if (self.nextUseTime > CurTime()) then
			return
		end

		self.nextUseTime = CurTime() + 2

		local network = ix.network
		local node = network and self:Node()
		local bRead, held = false

		if (network) then
			bRead, held = network.ReaderCheck(client, network.barrierClearance, node)
		end

		if (!bRead) then
			self:DisplayError()

			return
		end

		self:SetLocked(!self:GetLocked())

		network.Audit({record = held.record, card = held.card.serial, node = node},
			self:GetLocked() and "door locked" or "door unlocked", held.record)
	end

	-- Source hands a press of Use to the usable thing nearest the crosshair, and a lock sits by its door's
	-- handle, so a press aimed at the door would work the lock: a unit opening an open door would shut it, and
	-- anyone the reader won't take would be refused at a door that isn't locked. A press is the lock's only
	-- when aimed at it; the door takes any other as the engine would have given it, its PlayerUse rules first
	-- (sprinting at the door works the lock there, and refuses the door). The trace is the lock's own: the eye
	-- trace is kept for the whole tick, from before any turn in it.
	function ENT:Use(client)
		if (IsValid(self.door) and IsValid(client) and client:IsPlayer()
			and util.TraceLine(util.GetPlayerTrace(client)).Entity != self) then
			if (hook.Run("PlayerUse", client, self.door) != false) then
				self.door:Use(client, client, USE_ON, 1)
			end

			return
		end

		self:Toggle(client)
	end
else
	local glowMaterial = ix.util.GetMaterial("sprites/glow04_noz")
	local color_green = Color(0, 255, 0, 255)
	local color_blue = Color(0, 100, 255, 255)
	local color_red = Color(255, 50, 50, 255)

	function ENT:Draw()
		self:DrawModel()

		local color = color_green

		if (self:GetDisplayError()) then
			color = color_red
		elseif (self:GetLocked()) then
			color = color_blue
		end

		local position = self:GetPos() + self:GetUp() * -8.7 + self:GetForward() * -3.85 + self:GetRight() * -6

		render.SetMaterial(glowMaterial)
		render.DrawSprite(position, 10, 10, color)
	end
end
