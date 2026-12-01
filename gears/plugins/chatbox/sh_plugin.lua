
local PLUGIN = PLUGIN

PLUGIN.name = "Chatbox"
PLUGIN.author = "`impulse"
PLUGIN.description = "Replaces the chatbox to enable customization, autocomplete, and useful info."

if (CLIENT) then
	gr.chat.history = gr.chat.history or {} -- array of strings the player has entered into the chatbox
	gr.chat.currentCommand = ""
	gr.chat.currentArguments = {}

	gr.option.Add("chatNotices", gr.type.bool, false, {
		category = "chat"
	})

	gr.option.Add("chatTimestamps", gr.type.bool, false, {
		category = "chat"
	})

	gr.option.Add("chatFontScale", gr.type.number, 1, {
		category = "chat", min = 0.1, max = 2, decimals = 2,
		OnChanged = function()
			hook.Run("LoadFonts", gr.config.Get("font"), gr.config.Get("genericFont"))
			PLUGIN:CreateChat()
		end
	})

	gr.option.Add("chatOutline", gr.type.bool, false, {
		category = "chat"
	})

	-- tabs and their respective filters
	gr.option.Add("chatTabs", gr.type.string, "", {
		category = "chat",
		hidden = function()
			return true
		end
	})

	-- chatbox size and position
	gr.option.Add("chatPosition", gr.type.string, "", {
		category = "chat",
		hidden = function()
			return true
		end
	})

	function PLUGIN:CreateChat()
		if (IsValid(self.panel)) then
			self.panel:Remove()
		end

		self.panel = vgui.Create("grChatbox")
		self.panel:SetupTabs(util.JSONToTable(gr.option.Get("chatTabs", "")))
		self.panel:SetupPosition(util.JSONToTable(gr.option.Get("chatPosition", "")))

		hook.Run("ChatboxCreated")
	end

	function PLUGIN:TabExists(id)
		if (!IsValid(self.panel)) then
			return false
		end

		return self.panel.tabs:GetTabs()[id] != nil
	end

	function PLUGIN:SaveTabs()
		local tabs = {}

		for id, panel in pairs(self.panel.tabs:GetTabs()) do
			tabs[id] = panel:GetFilter()
		end

		gr.option.Set("chatTabs", util.TableToJSON(tabs))
	end

	function PLUGIN:SavePosition()
		local x, y = self.panel:GetPos()
		local width, height = self.panel:GetSize()

		gr.option.Set("chatPosition", util.TableToJSON({x, y, width, height}))
	end

	function PLUGIN:InitPostEntity()
		self:CreateChat()
	end

	function PLUGIN:PlayerBindPress(client, bind, pressed)
		bind = bind:lower()

		if (bind:find("messagemode") and pressed) then
			self.panel:SetActive(true)

			return true
		end
	end

	function PLUGIN:OnPauseMenuShow()
		if (!IsValid(gr.gui.chat) or !gr.gui.chat:GetActive()) then
			return
		end

		gr.gui.chat:SetActive(false)

		return false
	end

	function PLUGIN:HUDShouldDraw(element)
		if (element == "CHudChat") then
			return false
		end
	end

	function PLUGIN:ScreenResolutionChanged(oldWidth, oldHeight)
		self:CreateChat()
	end

	function PLUGIN:ChatText(index, name, text, messageType)
		if (messageType == "none" and IsValid(self.panel)) then
			self.panel:AddMessage(text)
		end
	end

	-- luacheck: globals chat
	chat.grAddText = chat.grAddText or chat.AddText

	function chat.AddText(...)
		if (IsValid(PLUGIN.panel)) then
			PLUGIN.panel:AddMessage(...)
		end

		-- log chat message to console
		local text = {}

		for _, v in ipairs({...}) do
			if (istable(v) or isstring(v)) then
				text[#text + 1] = v
			elseif (isentity(v) and v:IsPlayer()) then
				text[#text + 1] = team.GetColor(v:Team())
				text[#text + 1] = v:Name()
			elseif (type(v) != "IMaterial") then
				text[#text + 1] = tostring(v)
			end
		end

		text[#text + 1] = "\n"
		MsgC(unpack(text))
	end
else
	util.AddNetworkString("grChatMessage")

	net.Receive("grChatMessage", function(length, client)
		local text = net.ReadString()

		if ((client.grNextChat or 0) < CurTime() and isstring(text) and text:find("%S")) then
			local maxLength = gr.config.Get("chatMax")

			if (text:utf8len() > maxLength) then
				text = text:utf8sub(0, maxLength)
			end

			hook.Run("PlayerSay", client, text)
			client.grNextChat = CurTime() + 0.5
		end
	end)
end
