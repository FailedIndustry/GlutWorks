
-- You can change the default language by setting this in your schema.
gr.config.language = "english"

--[[
	DO NOT CHANGE ANYTHING BELOW THIS.

	This is the Helix main configuration file.
	This file DOES NOT set any configurations, instead it just prepares them.
	To set the configuration, there is a "Config" tab in the F1 menu for super admins and above.
	Use the menu to change the variables, not this file.
--]]

gr.config.Add("maxCharacters", 5, "The maximum number of characters a player can have.", nil, {
	data = {min = 1, max = 50},
	category = "characters"
})
gr.config.Add("color", Color(75, 119, 190, 255), "The main color theme for the framework.", function(oldValue, newValue)
	if (newValue.a != 255) then
		gr.config.Set("color", ColorAlpha(newValue, 255))
		return
	end

	if (CLIENT) then
		hook.Run("ColorSchemeChanged", newValue)
	end
end, {category = "appearance"})
gr.config.Add("font", "Roboto Th", "The font used to display titles.", function(oldValue, newValue)
	if (CLIENT) then
		hook.Run("LoadFonts", newValue, gr.config.Get("genericFont"))
	end
end, {category = "appearance"})

gr.config.Add("genericFont", "Roboto", "The font used to display generic texts.", function(oldValue, newValue)
	if (CLIENT) then
		hook.Run("LoadFonts", gr.config.Get("font"), newValue)
	end
end, {category = "appearance"})

gr.config.Add("maxAttributes", 100, "The maximum amount each attribute can be.", nil, {
	data = {min = 0, max = 100},
	category = "characters"
})
gr.config.Add("chatAutoFormat", true, "Whether or not to automatically capitalize and punctuate in-character text.", nil, {
	category = "Chat"
})
gr.config.Add("chatRange", 280, "The maximum distance a person's IC chat message goes to.", nil, {
	data = {min = 10, max = 5000, decimals = 1},
	category = "chat"
})
gr.config.Add("chatMax", 256, "The maximum amount of characters that can be sent in chat.", nil, {
	data = {min = 32, max = 1024},
	category = "chat"
})
gr.config.Add("chatColor", Color(255, 255, 150), "The default color for IC chat.", nil, {category = "chat"})
gr.config.Add("chatListenColor", Color(175, 255, 150), "The color for IC chat if you are looking at the speaker.", nil, {
	category = "chat"
})
gr.config.Add("oocDelay", 10, "The delay before a player can use OOC chat again in seconds.", nil, {
	data = {min = 0, max = 10000},
	category = "chat"
})
gr.config.Add("allowGlobalOOC", true, "Whether or not Global OOC is enabled.", nil, {
	category = "chat"
})
gr.config.Add("loocDelay", 0, "The delay before a player can use LOOC chat again in seconds.", nil, {
	data = {min = 0, max = 10000},
	category = "chat"
})
gr.config.Add("spawnTime", 5, "The time it takes to respawn.", nil, {
	data = {min = 0, max = 10000},
	category = "characters"
})
gr.config.Add("inventoryWidth", 6, "How many slots in a row there is in a default inventory.", nil, {
	data = {min = 0, max = 20},
	category = "characters"
})
gr.config.Add("inventoryHeight", 4, "How many slots in a column there is in a default inventory.", nil, {
	data = {min = 0, max = 20},
	category = "characters"
})
gr.config.Add("minNameLength", 4, "The minimum number of characters in a name.", nil, {
	data = {min = 4, max = 64},
	category = "characters"
})
gr.config.Add("maxNameLength", 32, "The maximum number of characters in a name.", nil, {
	data = {min = 16, max = 128},
	category = "characters"
})
gr.config.Add("minDescriptionLength", 16, "The minimum number of characters in a description.", nil, {
	data = {min = 0, max = 300},
	category = "characters"
})
gr.config.Add("saveInterval", 300, "How often characters save in seconds.", nil, {
	data = {min = 60, max = 3600},
	category = "characters"
})
gr.config.Add("walkSpeed", 130, "How fast a player normally walks.", function(oldValue, newValue)
	for _, v in player.Iterator()	do
		v:SetWalkSpeed(newValue)
	end
end, {
	data = {min = 75, max = 500},
	category = "characters"
})
gr.config.Add("runSpeed", 235, "How fast a player normally runs.", function(oldValue, newValue)
	for _, v in player.Iterator()	do
		v:SetRunSpeed(newValue)
	end
end, {
	data = {min = 75, max = 500},
	category = "characters"
})
gr.config.Add("walkRatio", 0.5, "How fast one goes when holding ALT.", nil, {
	data = {min = 0, max = 1, decimals = 1},
	category = "characters"
})
gr.config.Add("intro", true, "Whether or not the Helix intro is enabled for new players.", nil, {
	category = "appearance"
})
gr.config.Add("music", "music/hl2_song2.mp3", "The default music played in the character menu.", nil, {
	category = "appearance"
})
gr.config.Add("communityURL", "https://nebulous.cloud/", "The URL to navigate to when the community button is clicked.", nil, {
	category = "appearance"
})
gr.config.Add("communityText", "@community",
	"The text to display on the community button. You can use language phrases by prefixing with @", nil, {
	category = "appearance"
})
gr.config.Add("vignette", true, "Whether or not the vignette is shown.", nil, {
	category = "appearance"
})
gr.config.Add("scoreboardRecognition", false, "Whether or not recognition is used in the scoreboard.", nil, {
	category = "characters"
})
gr.config.Add("defaultMoney", 0, "The amount of money that players start with.", nil, {
	category = "characters",
	data = {min = 0, max = 1000}
})
gr.config.Add("minMoneyDropAmount", 1, "The minimum amount of money that can be dropped.", nil, {
	category = "characters",
	data = {min = 1, max = 1000}
})
gr.config.Add("allowVoice", false, "Whether or not voice chat is allowed.", function(oldValue, newValue)
	if (SERVER) then
		hook.Run("VoiceToggled", newValue)
	end
end, {
	category = "server"
})
gr.config.Add("voiceDistance", 600.0, "How far can the voice be heard.", function(oldValue, newValue)
	if (SERVER) then
		hook.Run("VoiceDistanceChanged", newValue)
	end
end, {
	category = "server",
	data = {min = 0, max = 5000, decimals = 1}
})
gr.config.Add("weaponAlwaysRaised", false, "Whether or not weapons are always raised.", nil, {
	category = "server"
})
gr.config.Add("weaponRaiseTime", 1, "The time it takes for a weapon to raise.", nil, {
	data = {min = 0.1, max = 60, decimals = 1},
	category = "server"
})
gr.config.Add("allowBusiness", true, "Whether or not business is enabled.", nil, {
	category = "server"
})
gr.config.Add("maxHoldWeight", 100, "The maximum weight that a player can carry in their hands.", nil, {
	data = {min = 1, max = 500},
	category = "interaction"
})
gr.config.Add("throwForce", 732, "How hard a player can throw the item that they're holding.", nil, {
	data = {min = 0, max = 8192},
	category = "interaction"
})
gr.config.Add("allowPush", true, "Whether or not pushing with hands is allowed.", nil, {
	category = "interaction"
})
gr.config.Add("itemPickupTime", 0.5, "How long it takes to pick up and put an item in your inventory.", nil, {
	data = {min = 0, max = 5, decimals = 1},
	category = "interaction"
})
gr.config.Add("year", 2015, "The current in-game year.", function(oldValue, newValue)
	if (SERVER and !gr.date.bSaving) then
		gr.date.ResolveOffset()
		gr.date.current:setyear(newValue)
		gr.date.Send()
	end
end, {
	data = {min = 1, max = 9999},
	category = "date"
})
gr.config.Add("month", 1, "The current in-game month.", function(oldValue, newValue)
	if (SERVER and !gr.date.bSaving) then
		gr.date.ResolveOffset()
		gr.date.current:setmonth(newValue)
		gr.date.Send()
	end
end, {
	data = {min = 1, max = 12},
	category = "date"
})
gr.config.Add("day", 1, "The current in-game day.", function(oldValue, newValue)
	if (SERVER and !gr.date.bSaving) then
		gr.date.ResolveOffset()
		gr.date.current:setday(newValue)
		gr.date.Send()
	end
end, {
	data = {min = 1, max = 31},
	category = "date"
})
gr.config.Add("secondsPerMinute", 60, "How many seconds it takes for a minute to pass in-game.", function(oldValue, newValue)
	if (SERVER and !gr.date.bSaving) then
		gr.date.UpdateTimescale(newValue)
		gr.date.Send()
	end
end, {
	data = {min = 0.01, max = 120},
	category = "date"
})