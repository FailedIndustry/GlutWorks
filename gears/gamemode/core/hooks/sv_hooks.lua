
util.AddNetworkString("grPlayerDeath")

function GM:PlayerInitialSpawn(client)
	client.grJoinTime = RealTime()

	if (client:IsBot()) then
		local botID = os.time() + client:EntIndex()
		local index = math.random(1, table.Count(gr.faction.indices))
		local faction = gr.faction.indices[index]

        local models = faction:GetModels( client )

        local model = models[ math.random( #models ) ]
        if ( istable( model ) ) then model = model[ 1 ] end

        if ( !isstring( model ) ) then model = "models/gman.mdl" end

		local character = gr.char.New({
			name = client:Name(),
			faction = faction and faction.uniqueID or "unknown",
			model = model,
		}, botID, client, client:SteamID64())
		character.isBot = true

		local inventory = gr.inventory.Create(gr.config.Get("inventoryWidth"), gr.config.Get("inventoryHeight"), botID)
		inventory:SetOwner(botID)
		inventory.noSave = true

		character.vars.inv = {inventory}

		gr.char.loaded[botID] = character

		character:Setup()
		client:Spawn()

		gr.chat.Send(nil, "connect", client:SteamName())

		return
	end

	gr.config.Send(client)
	gr.date.Send(client)

	client:LoadData(function(data)
		if (!IsValid(client)) then return end

		-- Don't use the character cache if they've connected to another server using the same database
		local address = gr.util.GetAddress()
		local bNoCache = client:GetData("lastIP", address) != address
		client:SetData("lastIP", address)

		net.Start("grDataSync")
			net.WriteTable(data or {})
			net.WriteUInt(client.grPlayTime or 0, 32)
		net.Send(client)

		gr.char.Restore(client, function(charList)
			if (!IsValid(client)) then return end

			MsgN("Loaded (" .. table.concat(charList, ", ") .. ") for " .. client:Name())

			for _, v in ipairs(charList) do
				gr.char.loaded[v]:Sync(client)
			end

			client.grCharList = charList

			net.Start("grCharacterMenu")
			net.WriteUInt(#charList, 6)

			for _, v in ipairs(charList) do
				net.WriteUInt(v, 32)
			end

			net.Send(client)

			client.grLoaded = true
			client:SetData("intro", true)

			for _, v in player.Iterator() do
				if (v:GetCharacter()) then
					v:GetCharacter():Sync(client)
				end
			end
		end, bNoCache)

		gr.chat.Send(nil, "connect", client:SteamName())
	end)

	client:SetNoDraw(true)
	client:SetNotSolid(true)
	client:Lock()
	client:SyncVars()

	timer.Simple(1, function()
		if (!IsValid(client)) then
			return
		end

		client:KillSilent()
		client:StripAmmo()
	end)
end

function GM:PlayerUse(client, entity)
	if (client:IsRestricted() or (isfunction(entity.GetEntityMenu) and entity:GetClass() != "gr_item")) then
		return false
	end

	return true
end

function GM:KeyPress(client, key)
	if (key == IN_RELOAD) then
		timer.Create("grToggleRaise"..client:SteamID(), gr.config.Get("weaponRaiseTime"), 1, function()
			if (IsValid(client)) then
				client:ToggleWepRaised()
			end
		end)
	elseif (key == IN_USE) then
		local data = {}
			data.start = client:GetShootPos()
			data.endpos = data.start + client:GetAimVector() * 96
			data.filter = client
		local entity = util.TraceLine(data).Entity

		if (IsValid(entity) and hook.Run("PlayerUse", client, entity)) then
			if (entity:IsDoor()) then
				local result = hook.Run("CanPlayerUseDoor", client, entity)

				if (result != false) then
					hook.Run("PlayerUseDoor", client, entity)
				end
			end
		end
	end
end

function GM:KeyRelease(client, key)
	if (key == IN_RELOAD) then
		timer.Remove("grToggleRaise" .. client:SteamID())
	elseif (key == IN_USE) then
		timer.Remove("grCharacterInteraction" .. client:SteamID())
	end
end

function GM:CanPlayerDropItem(client, item)

end

function GM:CanPlayerTakeItem(client, item)

end

function GM:CanPlayerCombineItem(client, item, other)

end

function GM:PlayerShouldTakeDamage(client, attacker)
	return client:GetCharacter() != nil
end

function GM:GetFallDamage(client, speed)
	return (speed - 580) * (100 / 444)
end

function GM:EntityTakeDamage(entity, dmgInfo)
	local inflictor = dmgInfo:GetInflictor()

	if (IsValid(inflictor) and inflictor:GetClass() == "gr_item") then
		dmgInfo:SetDamage(0)
		return
	end

	if (IsValid(entity.grPlayer)) then
		if (IsValid(entity.grHeldOwner)) then
			dmgInfo:SetDamage(0)
			return
		end

		if (dmgInfo:IsDamageType(DMG_CRUSH)) then
			if ((entity.grFallGrace or 0) < CurTime()) then
				if (dmgInfo:GetDamage() <= 10) then
					dmgInfo:SetDamage(0)
				end

				entity.grFallGrace = CurTime() + 0.5
			else
				return
			end
		end

		entity.grPlayer:TakeDamageInfo(dmgInfo)
	end
end

function GM:PrePlayerLoadedCharacter(client, character, lastChar)
	-- Reset all bodygroups
	client:ResetBodygroups()

	-- Remove all skins
	client:SetSkin(0)
end

function GM:PlayerLoadedCharacter(client, character, lastChar)
	local query = mysql:Update("gr_characters")
		query:Where("id", character:GetID())
		query:Update("last_join_time", math.floor(os.time()))
	query:Execute()

	if (lastChar) then
		local charEnts = lastChar:GetVar("charEnts") or {}

		for _, v in ipairs(charEnts) do
			if (v and IsValid(v)) then
				v:Remove()
			end
		end

		lastChar:SetVar("charEnts", nil)
	end

	if (character) then
		for _, v in pairs(gr.class.list) do
			if (v.faction == client:Team() and v.isDefault) then
				character:SetClass(v.index)

				break
			end
		end
	end

	if (IsValid(client.grRagdoll)) then
		client.grRagdoll.grNoReset = true
		client.grRagdoll.grIgnoreDelete = true
		client.grRagdoll:Remove()
	end

	local faction = gr.faction.indices[character:GetFaction()]
	local uniqueID = "grSalary" .. client:SteamID64()

	if (faction and faction.pay and faction.pay > 0) then
		timer.Create(uniqueID, faction.payTime or 300, 0, function()
			if (IsValid(client)) then
				if (hook.Run("CanPlayerEarnSalary", client, faction) != false) then
					local pay = hook.Run("GetSalaryAmount", client, faction) or faction.pay

					character:GiveMoney(pay)
					client:NotifyLocalized("salary", gr.currency.Get(pay))
				end
			else
				timer.Remove(uniqueID)
			end
		end)
	elseif (timer.Exists(uniqueID)) then
		timer.Remove(uniqueID)
	end

	hook.Run("PlayerLoadout", client)
end

function GM:CharacterLoaded(character)
	local client = character:GetPlayer()

	if (IsValid(client)) then
		local uniqueID = "grSaveChar"..client:SteamID()

		timer.Create(uniqueID, gr.config.Get("saveInterval"), 0, function()
			if (IsValid(client) and client:GetCharacter()) then
				client:GetCharacter():Save()
			else
				timer.Remove(uniqueID)
			end
		end)
	end
end

function GM:PlayerSay(client, text)
	local chatType, message, anonymous = gr.chat.Parse(client, text, true)

	if (chatType == "ic") then
		if (gr.command.Parse(client, message)) then
			return ""
		end
	end

	text = gr.chat.Send(client, chatType, message, anonymous)

	if (isstring(text) and chatType != "ic") then
		gr.log.Add(client, "chat", chatType and chatType:utf8upper() or "??", text)
	end

	hook.Run("PostPlayerSay", client, chatType, message, anonymous)
	return ""
end

function GM:CanAutoFormatMessage(client, chatType, message)
	return chatType == "ic" or chatType == "w" or chatType == "y"
end

function GM:PlayerSpawn(client)
	client:SetNoDraw(false)
	client:UnLock()
	client:SetNotSolid(false)
	client:SetMoveType(MOVETYPE_WALK)
	client:SetRagdolled(false)
	client:SetAction()
	client:SetDSP(1)

	hook.Run("PlayerLoadout", client)
end

-- Shortcuts for (super)admin only things.
local function IsAdmin(_, client)
	return client:IsAdmin()
end

-- Set the gamemode hooks to the appropriate shortcuts.
GM.PlayerGiveSWEP = IsAdmin
GM.PlayerSpawnEffect = IsAdmin
GM.PlayerSpawnSENT = IsAdmin

function GM:PlayerSpawnNPC(client, npcType, weapon)
	return client:IsAdmin() or client:GetCharacter():HasFlags("n")
end

function GM:PlayerSpawnSWEP(client, weapon, info)
	return client:IsAdmin()
end

function GM:PlayerSpawnProp(client)
	if (client:GetCharacter() and client:GetCharacter():HasFlags("e")) then
		return true
	end

	return false
end

function GM:PlayerSpawnRagdoll(client)
	if (client:GetCharacter() and client:GetCharacter():HasFlags("r")) then
		return true
	end

	return false
end

function GM:PlayerSpawnVehicle(client, model, name, data)
	if (client:GetCharacter()) then
		if (data.Category == "Chairs") then
			return client:GetCharacter():HasFlags("c")
		else
			return client:GetCharacter():HasFlags("C")
		end
	end

	return false
end

function GM:PlayerSpawnedEffect(client, model, entity)
	entity:SetNetVar("owner", client:GetCharacter():GetID())
end

function GM:PlayerSpawnedNPC(client, entity)
	entity:SetNetVar("owner", client:GetCharacter():GetID())
end

function GM:PlayerSpawnedProp(client, model, entity)
	entity:SetNetVar("owner", client:GetCharacter():GetID())
end

function GM:PlayerSpawnedRagdoll(client, model, entity)
	entity:SetNetVar("owner", client:GetCharacter():GetID())
end

function GM:PlayerSpawnedSENT(client, entity)
	entity:SetNetVar("owner", client:GetCharacter():GetID())
end

function GM:PlayerSpawnedSWEP(client, entity)
	entity:SetNetVar("owner", client:GetCharacter():GetID())
end

function GM:PlayerSpawnedVehicle(client, entity)
	entity:SetNetVar("owner", client:GetCharacter():GetID())
end

gr.allowedHoldableClasses = {
	["gr_item"] = true,
	["gr_money"] = true,
	["gr_shipment"] = true,
	["prop_physics"] = true,
	["prop_physics_override"] = true,
	["prop_physics_multiplayer"] = true,
	["prop_ragdoll"] = true
}

function GM:CanPlayerHoldObject(client, entity)
	if (gr.allowedHoldableClasses[entity:GetClass()]) then
		return true
	end
end

local voiceDistance = 360000
local function CalcPlayerCanHearPlayersVoice(listener)
	if (!IsValid(listener)) then
		return
	end

	listener.grVoiceHear = listener.grVoiceHear or {}

	local eyePos = listener:EyePos()
	for _, speaker in player.Iterator() do
		local speakerEyePos = speaker:EyePos()
		listener.grVoiceHear[speaker] = eyePos:DistToSqr(speakerEyePos) < voiceDistance
	end
end

function GM:InitializedConfig()
	gr.date.Initialize()

	voiceDistance = gr.config.Get("voiceDistance")
	voiceDistance = voiceDistance * voiceDistance
end

function GM:VoiceToggled(bAllowVoice)
	for _, v in player.Iterator() do
		local uniqueID = v:SteamID64() .. "grCanHearPlayersVoice"

		if (bAllowVoice) then
			timer.Create(uniqueID, 0.5, 0, function()
				CalcPlayerCanHearPlayersVoice(v)
			end)
		else
			timer.Remove(uniqueID)

			v.grVoiceHear = nil
		end
	end
end

function GM:VoiceDistanceChanged(distance)
	voiceDistance = distance * distance
end

-- Called when weapons should be given to a player.
function GM:PlayerLoadout(client)
	if (client.grSkipLoadout) then
		client.grSkipLoadout = nil

		return
	end

	client:SetWeaponColor(Vector(client:GetInfo("cl_weaponcolor")))
	client:StripWeapons()
	client:StripAmmo()
	client:SetLocalVar("blur", nil)

	local character = client:GetCharacter()

	-- Check if they have loaded a character.
	if (character) then
		client:SetupHands()
		-- Set their player model to the character's model.
		client:SetModel(character:GetModel())
		client:Give("gr_hands")
		client:SetWalkSpeed(gr.config.Get("walkSpeed"))
		client:SetRunSpeed(gr.config.Get("runSpeed"))
		client:SetHealth(character:GetData("health", client:GetMaxHealth()))

		local faction = gr.faction.indices[client:Team()]

		if (faction) then
			-- If their faction wants to do something when the player spawns, let it.
			if (faction.OnSpawn) then
				faction:OnSpawn(client)
			end

			-- @todo add docs for player:Give() failing if player already has weapon - which means if a player is given a weapon
			-- here due to the faction weapons table, the weapon's :Give call in the weapon base will fail since the player
			-- will already have it by then. This will cause issues for weapons that have pac data since the parts are applied
			-- only if the weapon returned by :Give() is valid

			-- If the faction has default weapons, give them to the player.
			if (faction.weapons) then
				for _, v in ipairs(faction.weapons) do
					client:Give(v)
				end
			end
		end

		-- Ditto, but for classes.
		local class = gr.class.list[client:GetCharacter():GetClass()]

		if (class) then
			if (class.OnSpawn) then
				class:OnSpawn(client)
			end

			if (class.weapons) then
				for _, v in ipairs(class.weapons) do
					client:Give(v)
				end
			end
		end

		-- Apply any flags as needed.
		gr.flag.OnSpawn(client)
		gr.attributes.Setup(client)

		hook.Run("PostPlayerLoadout", client)

		client:SelectWeapon("gr_hands")
	else
		client:SetNoDraw(true)
		client:Lock()
		client:SetNotSolid(true)
	end
end

function GM:PostPlayerLoadout(client)
	-- Reload All Attrib Boosts
	local character = client:GetCharacter()

	if (character:GetInventory()) then
		for k, _ in character:GetInventory():Iter() do
			k:Call("OnLoadout", client)

			if (k:GetData("equip") and k.attribBoosts) then
				for attribKey, attribValue in pairs(k.attribBoosts) do
					character:AddBoost(k.uniqueID, attribKey, attribValue)
				end
			end
		end
	end

	if (gr.config.Get("allowVoice")) then
		timer.Create(client:SteamID64() .. "grCanHearPlayersVoice", 0.5, 0, function()
			CalcPlayerCanHearPlayersVoice(client)
		end)
	end
end

local deathSounds = {
	Sound("vo/npc/male01/pain07.wav"),
	Sound("vo/npc/male01/pain08.wav"),
	Sound("vo/npc/male01/pain09.wav")
}

function GM:DoPlayerDeath(client, attacker, damageinfo)
	client:AddDeaths(1)

	if (hook.Run("ShouldSpawnClientRagdoll", client) != false) then
		client:CreateRagdoll()
	end

	if (IsValid(attacker) and attacker:IsPlayer()) then
		if (client == attacker) then
			attacker:AddFrags(-1)
		else
			attacker:AddFrags(1)
		end
	end

	net.Start("grPlayerDeath")
	net.Send(client)

	client:SetAction("@respawning", gr.config.Get("spawnTime", 5))
	client:SetDSP(31)
end

function GM:PlayerDeath(client, inflictor, attacker)
	local character = client:GetCharacter()

	if (character) then
		if (IsValid(client.grRagdoll)) then
			client.grRagdoll.grIgnoreDelete = true
			client:SetLocalVar("blur", nil)

			if (hook.Run("ShouldRemoveRagdollOnDeath", client) != false) then
				client.grRagdoll:Remove()
			end
		end

		client:SetNetVar("deathStartTime", CurTime())
		client:SetNetVar("deathTime", CurTime() + gr.config.Get("spawnTime", 5))

		character:SetData("health", nil)

		local deathSound = hook.Run("GetPlayerDeathSound", client)

		if (deathSound != false) then
			deathSound = deathSound or deathSounds[math.random(1, #deathSounds)]

			if (client:IsFemale() and !deathSound:find("female")) then
				deathSound = deathSound:gsub("male", "female")
			end

			client:EmitSound(deathSound)
		end

		local weapon = attacker:IsPlayer() and attacker:GetActiveWeapon()

		gr.log.Add(client, "playerDeath",
			attacker:GetName() ~= "" and attacker:GetName() or attacker:GetClass(), IsValid(weapon) and weapon:GetClass())
	end
end

local painSounds = {
	Sound("vo/npc/male01/pain01.wav"),
	Sound("vo/npc/male01/pain02.wav"),
	Sound("vo/npc/male01/pain03.wav"),
	Sound("vo/npc/male01/pain04.wav"),
	Sound("vo/npc/male01/pain05.wav"),
	Sound("vo/npc/male01/pain06.wav")
}

local drownSounds = {
	Sound("player/pl_drown1.wav"),
	Sound("player/pl_drown2.wav"),
	Sound("player/pl_drown3.wav"),
}

function GM:GetPlayerPainSound(client)
	if (client:WaterLevel() >= 3) then
		return drownSounds[math.random(1, #drownSounds)]
	end
end

function GM:PlayerHurt(client, attacker, health, damage)
	if ((client.grNextPain or 0) < CurTime() and health > 0) then
		local painSound = hook.Run("GetPlayerPainSound", client) or painSounds[math.random(1, #painSounds)]

		if (client:IsFemale() and !painSound:find("female")) then
			painSound = painSound:gsub("male", "female")
		end

		client:EmitSound(painSound)
		client.grNextPain = CurTime() + 0.33
	end

	gr.log.Add(client, "playerHurt", damage, attacker:GetName() ~= "" and attacker:GetName() or attacker:GetClass())
end

function GM:PlayerDeathThink(client)
	if (client:GetCharacter()) then
		local deathTime = client:GetNetVar("deathTime")

		if (deathTime and deathTime <= CurTime()) then
			client:Spawn()
		end
	end

	return false
end

function GM:PlayerDisconnected(client)
	client:SaveData()

	local character = client:GetCharacter()

	if (character) then
		local charEnts = character:GetVar("charEnts") or {}

		for _, v in ipairs(charEnts) do
			if (v and IsValid(v)) then
				v:Remove()
			end
		end

		hook.Run("OnCharacterDisconnect", client, character)
			character:Save()
		gr.chat.Send(nil, "disconnect", client:SteamName())
	end

	if (IsValid(client.grRagdoll)) then
		client.grRagdoll:Remove()
	end

	client:ClearNetVars()

	if (!client.grVoiceHear) then
		return
	end

	for _, v in player.Iterator() do
		if (!v.grVoiceHear) then
			continue
		end

		v.grVoiceHear[client] = nil
	end

	timer.Remove(client:SteamID64() .. "grCanHearPlayersVoice")
end

function GM:InitPostEntity()
	local doors = ents.FindByClass("prop_door_rotating")

	for _, v in ipairs(doors) do
		local parent = v:GetOwner()

		if (IsValid(parent)) then
			v.grPartner = parent
			parent.grPartner = v
		else
			for _, v2 in ipairs(doors) do
				if (v2:GetOwner() == v) then
					v2.grPartner = v
					v.grPartner = v2

					break
				end
			end
		end
	end

	timer.Simple(2, function()
		gr.entityDataLoaded = true
	end)
end

function GM:SaveData()
	gr.date.Save()
end

function GM:ShutDown()
	gr.shuttingDown = true
	gr.config.Save()

	hook.Run("SaveData")

	for _, v in player.Iterator() do
		v:SaveData()

		if (v:GetCharacter()) then
			v:GetCharacter():Save()
		end
	end
end

-- The server browser's name for the gamemode: the schema's name, with nothing of the engine's in front. The browser
-- groups servers by gamemode folder and titles the group with this.
function GM:GetGameDescription()
	return Schema and Schema.name or "Unknown"
end

function GM:OnPlayerUseBusiness(client, item)
	-- You can manipulate purchased items with this hook.
	-- does not requires any kind of return.
	-- ex) item:SetData("businessItem", true)
	-- then every purchased item will be marked as Business Item.
end

function GM:PlayerDeathSound()
	return true
end

function GM:InitializedSchema()
	game.ConsoleCommand("sbox_persist gr_"..Schema.folder.."\n")
end

-- Every class is registered by now, and the engine loads its page only once the map's entities are in.
function GM:InitializedPlugins()
	gr.data.CarryPersist("gr_" .. Schema.folder, Schema.formerFolder)
end

function GM:PlayerCanHearPlayersVoice(listener, speaker)
	if (!speaker:Alive()) then
		return false
	end

	local bCanHear = listener.grVoiceHear and listener.grVoiceHear[speaker]
	return bCanHear, true
end

function GM:PlayerCanPickupWeapon(client, weapon)
	local data = {}
		data.start = client:GetShootPos()
		data.endpos = data.start + client:GetAimVector() * 96
		data.filter = client
	local trace = util.TraceLine(data)

	if (trace.Entity == weapon and client:KeyDown(IN_USE)) then
		return true
	end

	return client.grWeaponGive
end

function GM:OnPhysgunFreeze(weapon, physObj, entity, client)
    -- Validate the physObj, to prevent errors on entities who have no physics object
    if (!IsValid(physObj)) then return false end

	-- Object is already frozen (!?)
	if (!physObj:IsMoveable()) then return false end
	if (entity:GetUnFreezable()) then return false end

	physObj:EnableMotion(false)

	-- With the jeep we need to pause all of its physics objects
	-- to stop it spazzing out and killing the server.
	if (entity:GetClass() == "prop_vehicle_jeep") then
		local objects = entity:GetPhysicsObjectCount()

		for i = 0, objects - 1 do
			entity:GetPhysicsObjectNum(i):EnableMotion(false)
		end
	end

	-- Add it to the player's frozen props
	client:AddFrozenPhysicsObject(entity, physObj)
	client:SendHint("PhysgunUnfreeze", 0.3)
	client:SuppressHint("PhysgunFreeze")

	return true
end

function GM:CanPlayerSuicide(client)
	return false
end

function GM:AllowPlayerPickup(client, entity)
	return false
end

function GM:PreCleanupMap()
	hook.Run("SaveData")
	hook.Run("PersistenceSave")
end

function GM:PostCleanupMap()
	gr.plugin.RunLoadData()
end

function GM:CharacterPreSave(character)
	local client = character:GetPlayer()

	for k, _ in character:GetInventory():Iter() do
		if (k.OnSave) then
			k:Call("OnSave", client)
		end
	end

	character:SetData("health", client:Alive() and client:Health() or nil)
end

timer.Create("grLifeGuard", 1, 0, function()
	for _, v in player.Iterator() do
		if (v:GetCharacter() and v:Alive() and hook.Run("ShouldPlayerDrowned", v) != false) then
			if (v:WaterLevel() >= 3) then
				if (!v.drowningTime) then
					v.drowningTime = CurTime() + 30
					v.nextDrowning = CurTime()
					v.drownDamage = v.drownDamage or 0
				end

				if (v.drowningTime < CurTime()) then
					if (v.nextDrowning < CurTime()) then
						v:ScreenFade(1, Color(0, 0, 255, 100), 1, 0)
						v:TakeDamage(10)
						v.drownDamage = v.drownDamage + 10
						v.nextDrowning = CurTime() + 1
					end
				end
			else
				if (v.drowningTime) then
					v.drowningTime = nil
					v.nextDrowning = nil
					v.nextRecover = CurTime() + 2
				end

				if (v.nextRecover and v.nextRecover < CurTime() and v.drownDamage > 0) then
					v.drownDamage = v.drownDamage - 10
					v:SetHealth(math.Clamp(v:Health() + 10, 0, v:GetMaxHealth()))
					v.nextRecover = CurTime() + 1
				end
			end
		end
	end
end)

net.Receive("grStringRequest", function(length, client)
	local time = net.ReadUInt(32)
	local text = net.ReadString()

	if (client.grStrReqs and client.grStrReqs[time]) then
		client.grStrReqs[time](text)
		client.grStrReqs[time] = nil
	end
end)

function GM:GetPreferredCarryAngles(entity)
	if (entity:GetClass() == "gr_item") then
		local itemTable = entity:GetItemTable()

		if (itemTable) then
			local preferedAngle = itemTable.preferedAngle

			if (preferedAngle) then -- I don't want to return something
				return preferedAngle
			end
		end
	end
end

function GM:PluginShouldLoad(uniqueID)
	return !gr.plugin.unloaded[uniqueID]
end

function GM:DatabaseConnected()
	-- Create the SQL tables if they do not exist.
	gr.db.LoadTables()
	gr.log.LoadTables()

	MsgC(Color(0, 255, 0), "Database Type: " .. gr.db.config.adapter .. ".\n")

	timer.Create("grDatabaseThink", 0.5, 0, function()
		mysql:Think()
	end)

	-- saves that name a class by its old name load as the class it is now
	local start = SysTime()
	local rewritten, changed = gr.data.CarryClasses()

	if (rewritten > 0) then
		MsgC(Color(0, 255, 100), string.format("[Gears] carried %d saved class names in %d files to their gr_ classes (%.1f ms)\n",
			changed, rewritten, (SysTime() - start) * 1000))
	end

	gr.plugin.RunLoadData()
end
