
local PLUGIN = PLUGIN

-- Wound motion is applied to render poses. The input angles still belong to the player.
PLUGIN.limp = {
	smoothing = 4.0,
	pelvisRoll = {4.0, 9.0},
	spinePitch = {3.0, 7.0},
	spineRoll = {2.5, 6.0},
	range = 1400
}

local state
local function ResetState()
	state = {shake = 0, limp = 0, torso = 0, head = 0}
end
ResetState()

local function ResetLimpBones(ply)
	if (!IsValid(ply) or !ply.grBodyLimpActive) then
		return
	end

	for _, boneName in ipairs({"ValveBiped.Bip01_Pelvis", "ValveBiped.Bip01_Spine"}) do
		local bone = ply:LookupBone(boneName)

		if (bone) then
			ply:ManipulateBoneAngles(bone, angle_zero)
		end
	end

	ply.grBodyLimpActive = nil
	ply.grBodyLimpPhase = nil
end

local function ClearAllLimpBones()
	for _, ply in player.Iterator() do
		ResetLimpBones(ply)
	end
end

local function Tremor(time)
	return math.sin(time) * 0.45 + math.sin(time * 1.63 + 1.4) * 0.35 + math.sin(time * 2.91 + 0.7) * 0.2
end

local function firstPerson(client)
	return IsValid(client) and client:Alive() and client:GetViewEntity() == client
		and !client:InVehicle() and client:GetObserverMode() == OBS_MODE_NONE
		and !IsValid(Entity(client:GetLocalVar("ragdoll", 0))) and !(client.CanOverrideView and client:CanOverrideView())
		and !(IsValid(ix.gui.menu) and ix.gui.menu:IsVisible())
		and !(IsValid(ix.gui.characterMenu) and ix.gui.characterMenu:IsVisible())
end

-- The handheld display uses the same grip as a weapon. Move its face and pointer plane together.
function gr.body.ApplyHeldMotion(pos, angles)
	if (ix.option.Get("reduceMotionEffects", false)) then return end
	local exposure = ix.plugin.Get("exposure")
	local cold = exposure and exposure:GetBodyState().shiver or 0
	local arm = state.shake
	if ((arm + cold) < 0.001 or !firstPerson(LocalPlayer())) then return end

	local now = RealTime()
	-- An injured arm drifts under the weight. Cold comes in short, finer bursts.
	local burst = math.max(0, math.sin(now * 2.9)) ^ 4 * cold
	local side = Tremor(now * 3.3) * arm + math.sin(now * 32) * burst * 0.32
	local lift = Tremor(now * 4.2 + 1.3) * arm + math.sin(now * 39 + 1) * burst * 0.26
	pos:Add(angles:Right() * (0.26 * side))
	pos:Add(angles:Up() * (0.20 * lift))
	angles.p = angles.p + lift * 1.05
	angles.y = angles.y + side * 0.85
	angles.r = angles.r + side * 2.3
end

function PLUGIN:CalcViewModelView(weapon, model, oldPos, oldAngles, pos, angles)
	gr.body.ApplyHeldMotion(pos, angles)
end

function PLUGIN:CalcView(client, origin, angles)
	if (state.torso + state.limp < 0.001 or ix.option.Get("reduceMotionEffects", false) or !firstPerson(client)) then return end
	-- Slow, oblique sway with the breath. A single shortened stride drops the eye on a bad leg.
	local breath = Tremor(RealTime() * 1.8) * state.torso
	local hitch = gr.body.StumbleStep(client) * state.limp
	angles.p = angles.p + 0.38 * breath + 0.32 * hitch
	angles.r = angles.r + 0.85 * breath - 0.58 * hitch
	origin.z = origin.z - 1.55 * hitch
end

local defocus = Material("pp/blurscreen")
function PLUGIN:RenderScreenspaceEffects()
	if (state.head < 0.01 or render.GetRenderTarget() or !firstPerson(LocalPlayer())) then return end
	local focus = 0.62
	if (!ix.option.Get("reduceMotionEffects", false)) then
		focus = 0.60 + 0.40 * math.sin(RealTime() * 1.7)
	end
	defocus:SetFloat("$blur", state.head * focus * 4.8)
	defocus:Recompute()
	render.UpdateScreenEffectTexture()
	render.SetMaterial(defocus)
	render.DrawScreenQuad()
end

local function woundStrength(wound)
	if (!wound) then return 0 end
	local amount = math.Clamp((tonumber(wound.severity) or 0) / 100, 0, 1)
	if (wound.kind != "gunshot") then amount = amount * 0.55 end
	if (wound.state == "dressed") then amount = amount * 0.5 end
	return amount
end

local function UpdateLimpBones(frameTime)
	local bEnabled = ix.config.Get("bodyWoundsEnabled", true)
	local origin = EyePos()
	local maxDistSqr = PLUGIN.limp.range ^ 2

	for _, ply in player.Iterator() do
		local effects = bEnabled and ply:GetNetVar("bodyWoundEffects")
		local legPenalty = istable(effects) and tonumber(effects.legs) or 0
		local speed = ply:GetVelocity():Length2D()
		local bLimping = bEnabled and legPenalty > 0 and ply:Alive() and !ply:IsDormant()
			and ply:OnGround() and !ply:InVehicle() and speed > 15
			and ply:GetMoveType() != MOVETYPE_NOCLIP and !ply:GetNoDraw()
			and origin:DistToSqr(ply:EyePos()) <= maxDistSqr

		if (bLimping) then
			local cadence = math.Clamp(speed / 36, 2.2, 5.5)
			ply.grBodyLimpPhase = (ply.grBodyLimpPhase or (ply:EntIndex() * 0.9)) + frameTime * cadence

			local frac = math.Clamp(legPenalty / 0.35, 0, 1)
			local hitch = math.max(0, math.sin(ply.grBodyLimpPhase)) ^ 2
			local pelvis = ply:LookupBone("ValveBiped.Bip01_Pelvis")
			local spine = ply:LookupBone("ValveBiped.Bip01_Spine")

			if (pelvis) then
				ply:ManipulateBoneAngles(pelvis, Angle(0, 0, hitch * Lerp(frac, PLUGIN.limp.pelvisRoll[1], PLUGIN.limp.pelvisRoll[2])))
			end

			if (spine) then
				ply:ManipulateBoneAngles(spine, Angle(
					hitch * Lerp(frac, PLUGIN.limp.spinePitch[1], PLUGIN.limp.spinePitch[2]),
					0,
					-hitch * Lerp(frac, PLUGIN.limp.spineRoll[1], PLUGIN.limp.spineRoll[2])
				))
			end

			ply.grBodyLimpActive = true
		elseif (ply.grBodyLimpActive) then
			ResetLimpBones(ply)
		end
	end
end

function PLUGIN:GetWoundTremorState()
	return state
end

function PLUGIN:Think()
	local client = LocalPlayer()

	if (!IsValid(client)) then
		return
	end

	local frameTime = RealFrameTime()
	UpdateLimpBones(frameTime)

	local character = client:GetCharacter()
	local bActive = ix.config.Get("bodyWoundsEnabled", true) and character != nil and client:Alive()
		and client:GetViewEntity() == client
		and !(IsValid(ix.gui.characterMenu) and !ix.gui.characterMenu:IsClosing())

	if (!bActive) then
		if (state.character) then
			ResetState()
		end

		return
	end

	if (state.character != character:GetID()) then
		ResetState()
		state.character = character:GetID()
	end

	local wounds = gr.body.GetWounds(client)
	local rate = frameTime * self.limp.smoothing
	state.shake = math.Approach(state.shake, woundStrength(wounds.arms), rate)
	state.torso = math.Approach(state.torso, math.max(woundStrength(wounds.chest), woundStrength(wounds.waist) * 0.75), rate)
	state.head = math.Approach(state.head, woundStrength(wounds.head), rate)
	local leg = math.max(woundStrength(wounds.legs), woundStrength(wounds.feet))
	state.limp = math.Approach(state.limp, leg, rate)
end

function PLUGIN:PopulateCharacterInfo(client, character, tooltip)
	if (!ix.config.Get("bodyWoundsEnabled", true) or !IsValid(client) or !client:Alive()) then
		return
	end

	local effects = client:GetNetVar("bodyWoundEffects")

	if (!istable(effects)) then
		return
	end

	local harmColor = gr.body and gr.body.COLORS and gr.body.COLORS.harm

	if (isnumber(effects.legs) and effects.legs > 0) then
		local row = tooltip:AddRowAfter("description", "grBodyLimp")
		row:SetText("Walking with a limp.")

		if (harmColor) then
			row:SetBackgroundColor(harmColor)
		end

		row:SizeToContents()
	end

	if (isnumber(effects.arms) and effects.arms > 0) then
		local row = tooltip:AddRowAfter("description", "grBodyArmInjury")
		row:SetText("Favouring an injured arm.")

		if (harmColor) then
			row:SetBackgroundColor(harmColor)
		end

		row:SizeToContents()
	end
end

function PLUGIN:CharacterLoaded()
	ResetState()
end

function PLUGIN:ShutDown()
	ClearAllLimpBones()
end
