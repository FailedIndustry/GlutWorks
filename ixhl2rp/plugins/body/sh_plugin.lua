
local PLUGIN = PLUGIN

PLUGIN.name = "Body"
PLUGIN.author = "GlutWorks"
PLUGIN.description = "Canonical body region map and persistent per-region wounds with felt effects and bandage treatment."
PLUGIN.readme = [[
Defines the single canonical body region vocabulary (`gr.body` in libs/sh_body.lua):
`head`, `chest`, `waist`, `arms`, `legs`, `feet`.

Hits (`gr.body.HitGroupToRegion`), garment coverage (`ITEM.regions`, `ITEM.regionWearShare`,
`gr.body.CoversRegion`, `gr.body.GetCoveringGarments`), garment pockets and concealment
(`ITEM.pockets`, `gr.body.GetItemPockets`, `gr.body.BASE_PLACES`), frisk order
(`gr.body.FRISK_ORDER`), and persistent regional wounds (`libs/sh_wounds.lua`, `sv_wounds.lua`,
`cl_wounds.lua`) all use the same region IDs with no translation between plugins.
]]

gr.config.Add("bodyWoundsEnabled", true, "Whether slash and gunshot hits leave persistent regional wounds with felt effects.", nil, {
	category = "Body"
})

gr.config.Add("bodyWoundHealTime", 180, "Seconds for a full-severity dressed wound to heal completely.", nil, {
	data = {min = 30, max = 1800},
	category = "Body"
})

-- A short catch on the loaded leg, using predicted time on both sides. At rest or in
-- the air there is no stride to interrupt. The first-person dip follows this same beat.
function gr.body.StumbleStep(client)
	if (client:GetMoveType() != MOVETYPE_WALK or !client:OnGround() or client:WaterLevel() >= 2
		or client:GetVelocity():Length2DSqr() < 25 * 25) then return 0 end
	return math.max(0, math.sin(CurTime() * 4.5 + client:EntIndex())) ^ 6
end

-- Shared so client prediction and server movement agree without rubber-banding.
-- Scales movement speed and returns nothing so exposure, stamina and other hooks still run.
function PLUGIN:SetupMove(client, moveData)
	if (!gr.config.Get("bodyWoundsEnabled", true) or !IsValid(client) or !client:Alive()) then
		return
	end

	if (client:GetMoveType() == MOVETYPE_NOCLIP or client:GetObserverMode() != OBS_MODE_NONE) then
		return
	end

	local scale = gr.body.GetLegSpeedScale(client)

	if (scale < 1) then
		scale = scale - (1 - scale) * 0.64 * gr.body.StumbleStep(client)
		moveData:SetMaxClientSpeed(moveData:GetMaxClientSpeed() * scale)
		moveData:SetMaxSpeed(moveData:GetMaxSpeed() * scale)
	end
end

--- Combined stamina regeneration multiplier from survival needs and thermal exposure.
function gr.body.GetStaminaRegenScale(client)
	if (!IsValid(client)) then
		return 1
	end

	local character = client:GetCharacter()

	if (!character) then
		return 1
	end

	local scale = 1
	local survival = gr.plugin.Get("survivaladditions")

	if (survival and isfunction(survival.GetStaminaScale)) then
		scale = scale * survival:GetStaminaScale(character)
	end

	if (gr.exposure and isfunction(gr.exposure.GetStaminaRegenScale) and gr.exposure.Applies(client) and character.GetTemperature) then
		scale = scale * gr.exposure.GetStaminaRegenScale(character:GetTemperature())
	end

	return scale
end

-- Shared so client prediction and server stamina agree, and one hook combines all regen penalties.
function PLUGIN:AdjustStaminaOffset(client, offset)
	if (!isnumber(offset) or offset <= 0) then
		return
	end

	local scale = gr.body.GetStaminaRegenScale(client)

	if (scale < 1) then
		return offset * scale
	end
end

gr.util.Include("sv_wounds.lua")
gr.util.Include("cl_wounds.lua")

gr.command.Add("CharSetWound", {
	description = "@cmdCharSetWound",
	privilege = "Manage Character Attributes",
	adminOnly = true,
	arguments = {
		gr.type.character,
		gr.type.string,
		gr.type.string,
		gr.type.number
	},
	OnRun = function(self, client, target, region, kind, severity)
		region = string.lower(string.Trim(region or ""))
		kind = string.lower(string.Trim(kind or ""))

		if (!gr.body.IsRegion(region)) then
			return "@bodyInvalidRegion"
		end

		local amount = math.Round(tonumber(severity) or 0)
		local targetClient = target:GetPlayer()

		if (amount <= 0) then
			if (IsValid(targetClient)) then
				gr.body.RemoveWound(targetClient, region)
			else
				local wounds = target:GetData("wounds", {})
				wounds[region] = nil
				target:SetData("wounds", wounds)
			end

			for _, v in ipairs(player.GetAll()) do
				if (self:OnCheckAccess(v) or v == targetClient) then
					v:NotifyLocalized("bodyClearedRegionWound", client:GetName(), target:GetName(), region)
				end
			end

			return
		end

		if (!gr.body.IsWoundKind(kind)) then
			return "@bodyInvalidWoundKind"
		end

		amount = math.Clamp(amount, 1, 100)

		if (IsValid(targetClient)) then
			gr.body.SetWound(targetClient, region, kind, amount)
		else
			local wounds = target:GetData("wounds", {})
			wounds[region] = {
				kind = kind,
				region = region,
				severity = amount,
				state = "open",
				dressedAt = nil
			}
			target:SetData("wounds", wounds)
		end

		for _, v in ipairs(player.GetAll()) do
			if (self:OnCheckAccess(v) or v == targetClient) then
				v:NotifyLocalized("bodySetWound", client:GetName(), kind, amount, target:GetName(), region)
			end
		end
	end
})

gr.command.Add("CharClearWounds", {
	description = "@cmdCharClearWounds",
	privilege = "Manage Character Attributes",
	adminOnly = true,
	arguments = {
		gr.type.character
	},
	OnRun = function(self, client, target)
		local targetClient = target:GetPlayer()

		if (IsValid(targetClient)) then
			gr.body.ClearWounds(targetClient)
		else
			target:SetData("wounds", {})
		end

		for _, v in ipairs(player.GetAll()) do
			if (self:OnCheckAccess(v) or v == targetClient) then
				v:NotifyLocalized("bodyClearedWounds", client:GetName(), target:GetName())
			end
		end
	end
})
