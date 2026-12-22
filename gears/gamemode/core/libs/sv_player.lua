local playerMeta = FindMetaTable("Player")

-- Player data (outside of characters) handling.
do
	util.AddNetworkString("grData")
	util.AddNetworkString("grDataSync")

	function playerMeta:LoadData(callback)
		local name = self:SteamName()
		local steamID64 = self:SteamID64()
		local timestamp = math.floor(os.time())
		local ip = self:IPAddress():match("%d+%.%d+%.%d+%.%d+")

		local query = mysql:Select("gr_players")
			query:Select("data")
			query:Select("play_time")
			query:Where("steamid", steamID64)
			query:Callback(function(result)
				if (IsValid(self) and istable(result) and #result > 0 and result[1].data) then
					local updateQuery = mysql:Update("gr_players")
						updateQuery:Update("last_join_time", timestamp)
						updateQuery:Update("address", ip)
						updateQuery:Where("steamid", steamID64)
					updateQuery:Execute()

					self.grPlayTime = tonumber(result[1].play_time) or 0
					self.grData = util.JSONToTable(result[1].data)

					if (callback) then
						callback(self.grData)
					end
				else
					local insertQuery = mysql:Insert("gr_players")
						insertQuery:Insert("steamid", steamID64)
						insertQuery:Insert("steam_name", name)
						insertQuery:Insert("play_time", 0)
						insertQuery:Insert("address", ip)
						insertQuery:Insert("last_join_time", timestamp)
						insertQuery:Insert("data", util.TableToJSON({}))
					insertQuery:Execute()

					if (callback) then
						callback({})
					end
				end
			end)
		query:Execute()
	end

	function playerMeta:SaveData()
		if (self:IsBot()) then return end

		local name = self:SteamName()
		local steamID64 = self:SteamID64()

		local query = mysql:Update("gr_players")
			query:Update("steam_name", name)
			query:Update("play_time", math.floor((self.grPlayTime or 0) + (RealTime() - (self.grJoinTime or RealTime() - 1))))
			query:Update("data", util.TableToJSON(self.grData))
			query:Where("steamid", steamID64)
		query:Execute()
	end

	function playerMeta:SetData(key, value, bNoNetworking)
		self.grData = self.grData or {}
		self.grData[key] = value

		if (!bNoNetworking) then
			net.Start("grData")
				net.WriteString(key)
				net.WriteType(value)
			net.Send(self)
		end
	end
end

-- Whitelisting information for the player.
do
	function playerMeta:SetWhitelisted(faction, whitelisted)
		if (!whitelisted) then
			whitelisted = nil
		end

		local data = gr.faction.indices[faction]

		if (data) then
			local whitelists = self:GetData("whitelists", {})
			whitelists[Schema.folder] = whitelists[Schema.folder] or {}
			whitelists[Schema.folder][data.uniqueID] = whitelisted and true or nil

			self:SetData("whitelists", whitelists)
			self:SaveData()

			return true
		end

		return false
	end
end

do
	playerMeta.grGive = playerMeta.grGive or playerMeta.Give

	function playerMeta:Give(className, bNoAmmo)
		local weapon

		self.grWeaponGive = true
			weapon = self:grGive(className, bNoAmmo)
		self.grWeaponGive = nil

		return weapon
	end
end
