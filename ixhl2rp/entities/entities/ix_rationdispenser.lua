
AddCSLuaFile()

ENT.Type = "anim"
ENT.PrintName = "Ration Dispenser"
ENT.Category = "HL2 RP"
ENT.Spawnable = true
ENT.AdminOnly = true
ENT.PhysgunDisable = true
ENT.bNoPersist = true

ENT.Displays = {
	[1] = {"INSERT ID", color_white, true},
	[2] = {"CHECKING", Color(255, 200, 0)},
	[3] = {"DISPENSING", Color(0, 255, 0)},
	[4] = {"FREQ. LIMIT", Color(255, 0, 0)},
	[5] = {"WAIT", Color(255, 200, 0)},
	[6] = {"OFFLINE", Color(255, 0, 0), true},
	[7] = {"INSERT ID", Color(255, 0, 0)},
	[8] = {"PREPARING", Color(0, 255, 0)}
}

function ENT:SetupDataTables()
	self:NetworkVar("Int", 0, "Display")
	self:NetworkVar("Bool", 1, "Enabled")
	-- The stock inventory's ID, the way ix_container carries its (cityeconomy owns the stock).
	self:NetworkVar("Int", 1, "ID")
end

function ENT:GetInventory()
	return ix.item.inventories[self:GetID()]
end

if (SERVER) then
	function ENT:SpawnFunction(client, trace)
		local dispenser = ents.Create("ix_rationdispenser")

		dispenser:SetPos(trace.HitPos)
		dispenser:SetAngles(trace.HitNormal:Angle())
		dispenser:Spawn()
		dispenser:Activate()
		dispenser:SetEnabled(true)

		Schema:SaveRationDispensers()
		return dispenser
	end

	function ENT:Initialize()
		self:SetModel("models/props_junk/watermelon01.mdl")
		self:SetSolid(SOLID_VPHYSICS)
		self:SetMoveType(MOVETYPE_VPHYSICS)
		self:DrawShadow(false)
		self:SetUseType(SIMPLE_USE)
		self:SetDisplay(1)
		self:SetEnabled(true)

		self.dispenser = ents.Create("prop_dynamic")
		self.dispenser:SetModel("models/props_combine/combine_dispenser.mdl")
		self.dispenser:SetPos(self:GetPos())
		self.dispenser:SetAngles(self:GetAngles())
		self.dispenser:SetParent(self)
		self.dispenser:Spawn()
		self.dispenser:Activate()
		self:DeleteOnRemove(self.dispenser)

		self.dummy = ents.Create("prop_physics")
		self.dummy:SetModel("models/weapons/w_package.mdl")
		self.dummy:SetPos(self:GetPos())
		self.dummy:SetAngles(self:GetAngles())
		self.dummy:SetMoveType(MOVETYPE_NONE)
		self.dummy:SetNotSolid(true)
		self.dummy:SetNoDraw(true)
		self.dummy:SetParent(self.dispenser, 1)
		self.dummy:Spawn()
		self.dummy:Activate()
		self:DeleteOnRemove(self.dummy)

		local physics = self.dispenser:GetPhysicsObject()
		physics:EnableMotion(false)
		physics:Sleep()

		self.canUse = true
		self.nextUseTime = CurTime()

		-- A dispenser restored by LoadRationDispensers gets its old stock inventory back
		-- there; a new one is set up stocked-empty by cityeconomy, which owns the stock,
		-- the ration config and the operator terminal. Without that plugin the dispenser
		-- keeps its old behaviour: free rations, Combine Use as the enable toggle.
		local economy = ix.plugin.list.cityeconomy

		if (economy and !self.ixRestoring) then
			economy:SetupRationDispenser(self)
		end
	end

	function ENT:SetInventory(inventory)
		if (inventory) then
			self:SetID(inventory:GetID())
		end
	end

	-- `data` is what cityeconomy took out of the stock for this ration ({contents, tokens});
	-- the spawned ration item carries it, and opening the ration grants exactly that.
	function ENT:SpawnRation(callback, releaseDelay, data)
		releaseDelay = releaseDelay or 1.2

		local itemTable = ix.item.Get("ration")

		self.dummy:SetModel(itemTable:GetModel())
		self.dummy:SetNoDraw(false)

		if (callback) then
			callback()
		end

		timer.Simple(releaseDelay, function()
			ix.item.Spawn("ration", self.dummy:GetPos(), function(item, entity)
				self.dummy:SetNoDraw(true)
			end, self.dummy:GetAngles(), data)

			-- display cooldown notice
			timer.Simple(releaseDelay, function()
				self:SetDisplay(5)
			end)

			-- make dispenser usable
			timer.Simple(releaseDelay + 4, function()
				self.canUse = true
				self:SetDisplay(1)
			end)
		end)
	end

	function ENT:StartDispense(data)
		self:SetDisplay(3)
		self:SpawnRation(function()
			self.dispenser:Fire("SetAnimation", "dispense_package")
			self:EmitSound("ambient/machines/combine_terminal_idle4.wav")
		end, nil, data)
	end

	function ENT:DisplayError(id, length)
		id = id or 6
		length = length or 2

		self:SetDisplay(id)
		self:EmitSound("buttons/combine_button_locked.wav")
		self.canUse = false

		timer.Simple(length, function()
			self:SetDisplay(1)
			self.canUse = true
		end)
	end

	function ENT:Use(client)
		if (!self.canUse or self.nextUseTime > CurTime()) then
			return
		end

		if (client:Team() == FACTION_CITIZEN) then
			if (!self:GetEnabled()) then
				self:DisplayError(6)
				return
			end

			-- An unstocked station sits OFFLINE (its display stays there until a draw
			-- succeeds) and turns the citizen away without touching their card.
			local economy = ix.plugin.list.cityeconomy

			if (economy and !economy:CanDispenseRation(self)) then
				self:SetDisplay(6)
				self:EmitSound("buttons/combine_button_locked.wav")
				return
			end

			local cid = client:GetCharacter():GetInventory():HasItem("cid")

			if (!cid) then
				self:DisplayError(7)
				return
			end

			-- display checking message
			self.canUse = false
			self:SetDisplay(2)
			self:EmitSound("ambient/machines/combine_terminal_idle2.wav")

			-- check cid ration time and dispense if allowed
			timer.Simple(math.random(1.8, 2.2), function()
				if (!IsValid(self)) then return end

				if (cid:GetData("nextRationTime", 0) < os.time()) then
					-- A stocked station (cityeconomy) takes the ration out of its stock
					-- here, claimed now rather than when the ration drops so a second
					-- dispenser cannot serve the same card during the ten second
					-- animation. When the stock cannot cover it the station sits
					-- OFFLINE and the card is not put on cooldown: an empty station is
					-- a normal thing to find, not a citizen's lost ration.
					local data

					if (economy) then
						data = economy:CommitRationDraw(self, cid)

						if (!data) then
							self:SetDisplay(6)
							self:EmitSound("buttons/combine_button_locked.wav")
							self.canUse = true
							return
						end
					else
						cid:SetData("nextRationTime", os.time() + ix.config.Get("rationInterval", 1))
					end

					self:SetDisplay(8)
					self:EmitSound("ambient/machines/combine_terminal_idle3.wav")

					timer.Simple(10.2, function()
						if (IsValid(self)) then
							self:StartDispense(data)
						end
					end)
				else
					self:DisplayError(4)
				end
			end)
		else
			-- An operator's Use opens the station's terminal (cityeconomy), where the old
			-- enable toggle now lives; citizens above keep the draw flow.
			local economy = ix.plugin.list.cityeconomy

			if (economy and economy:IsOperator(client, self)) then
				economy:OpenRationTerminal(client, self)
				self:EmitSound("buttons/combine_button1.wav")
				self.nextUseTime = CurTime() + 2
			elseif (!economy and client:IsCombine()) then
				self:SetEnabled(!self:GetEnabled())
				self:EmitSound(self:GetEnabled() and "buttons/combine_button1.wav" or "buttons/combine_button2.wav")

				Schema:SaveRationDispensers()
				self.nextUseTime = CurTime() + 2
			end
		end
	end

	function ENT:OnRemove()
		if (!ix.shuttingDown and !Schema.bCleaningUp) then
			Schema:SaveRationDispensers()
		end
	end
else
	surface.CreateFont("ixRationDispenser", {
		font = "Default",
		size = 32,
		antialias = false
	})

	function ENT:Draw()
		local position, angles = self:GetPos(), self:GetAngles()
		local display = self:GetEnabled() and self.Displays[self:GetDisplay()] or self.Displays[6]

		angles:RotateAroundAxis(angles:Forward(), 90)
		angles:RotateAroundAxis(angles:Right(), 270)

		cam.Start3D2D(position + self:GetForward() * 7.6 + self:GetRight()*  8.5 + self:GetUp() * 3, angles, 0.1)
			render.PushFilterMin(TEXFILTER.NONE)
			render.PushFilterMag(TEXFILTER.NONE)

			surface.SetDrawColor(color_black)
			surface.DrawRect(10, 16, 153, 40)

			surface.SetDrawColor(60, 60, 60)
			surface.DrawOutlinedRect(9, 16, 155, 40)

			local alpha = display[3] and 255 or math.abs(math.cos(RealTime() * 2) * 255)
			local color = ColorAlpha(display[2], alpha)

			draw.SimpleText(display[1], "ixRationDispenser", 86, 36, color, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)

			render.PopFilterMin()
			render.PopFilterMag()
		cam.End3D2D()
	end
end