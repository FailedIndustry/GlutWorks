
local PLUGIN = PLUGIN

PLUGIN.name = "Ties"
PLUGIN.author = "GlutWorks"
PLUGIN.description = "Being tied outlasts quitting, and someone tied and left alone works loose in time."

-- How near someone has to be, in units, to keep a tied person from working at the tie, and how often (seconds)
-- that's looked at.
PLUGIN.watchDistance = 400
PLUGIN.interval = 5

ix.config.Add("tieWorkLooseTime", 300, "How long someone tied takes to work loose, counted only while nobody is near enough to watch them (seconds).", nil, {
	data = {min = 10, max = 3600},
	category = "Ties"
})

ix.lang.AddTable("english", {
	tieGives = "The tie around your wrists is starting to give.",
	tieLoose = "You work a hand free. The tie comes off."
})

if (CLIENT) then return end

-- The tie is the character's: data `tied`, the seconds they've worked at it.
function PLUGIN:OnPlayerRestricted(client)
	local character = client:GetCharacter()

	character:SetData("tied", character:GetData("tied", 0))
end

function PLUGIN:OnPlayerUnRestricted(client)
	client:GetCharacter():SetData("tied", nil)
end

function PLUGIN:PlayerDeath(client)
	local character = client:GetCharacter()

	if (character) then
		character:SetData("tied", nil)
	end
end

-- The loadout unties whoever it's for (Schema:PlayerLoadout), so the tie goes back on after it: at once, and their
-- hands are emptied a tick later, when every plugin has given what it gives here (doors, the keys).
function PLUGIN:PostPlayerLoadout(client)
	if (!client:GetCharacter():GetData("tied")) then
		return
	end

	client:SetNetVar("restricted", true)

	timer.Simple(0, function()
		if (IsValid(client) and client:IsRestricted()) then
			client:SetRestricted(true)
		end
	end)
end

-- Quitting leaves a tied person's body where it is until they're back, and the train out won't take them.
function PLUGIN:ShouldSleepWhileAway(client, character)
	if (client:IsRestricted()) then
		return true
	end
end

local function IsAwake(client)
	return client:Alive() and client:GetCharacter() and !IsValid(client.ixRagdoll)
end

--- Whether anyone awake and untied is near enough to a tied person to watch them, with nothing in between. Staff in
-- noclip don't count.
function PLUGIN:IsWatched(client)
	for _, v in player.Iterator() do
		if (v != client and IsAwake(v) and !v:IsRestricted() and !v.ixObsData and
			v:GetPos():DistToSqr(client:GetPos()) <= self.watchDistance ^ 2 and client:Visible(v)) then
			return true
		end
	end

	return false
end

local function Feel(client, phrase)
	local immersion = ix.plugin.list.immersion

	if (immersion) then
		immersion:SendPrivate(client, L(phrase, client))
	end
end

--- Everyone tied, awake and unwatched gets `interval` seconds further with their tie.
function PLUGIN:WorkLoose()
	local time = ix.config.Get("tieWorkLooseTime", 300)

	for _, v in player.Iterator() do
		if (!v:IsRestricted() or !IsAwake(v) or self:IsWatched(v)) then continue end

		local character = v:GetCharacter()
		local before = character:GetData("tied", 0)
		local worked = before + self.interval

		if (worked >= time) then
			v:SetRestricted(false)
			Feel(v, "tieLoose")
		else
			character:SetData("tied", worked)

			if (before < time / 2 and worked >= time / 2) then
				Feel(v, "tieGives")
			end
		end
	end
end

timer.Create("ixTies", PLUGIN.interval, 0, function()
	PLUGIN:WorkLoose()
end)
