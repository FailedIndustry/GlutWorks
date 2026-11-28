local PLUGIN = PLUGIN

-- The ration station operator terminal and the depot import panel. The terminal is a Combine
-- terminal -- the documented screen-UI exception -- in the plain DFrame style of the datafile
-- and application terminals, and only an operator the server sent it to ever sees it; every
-- value it sends back is validated again server-side (sv_ration.lua). The depot's imports are
-- a short list of choices, so they go on ix.worldui beside the pad like any other list.

local function ItemName(uniqueID)
	local itemTable = ix.item.list[uniqueID]

	return itemTable and L(itemTable.name) or uniqueID
end

netstream.Hook("ixRationTerminalOpen", function(data)
	if (!istable(data) or !IsValid(data.entity) or !istable(data.config)) then
		return
	end

	if (IsValid(PLUGIN.rationTerminal)) then
		PLUGIN.rationTerminal:Remove()
	end

	local entity = data.entity
	-- The contents being edited, copied out of what the server sent; the server re-validates
	-- the whole list when it comes back, so this side only keeps it presentable.
	local contents = {}

	for _, entry in ipairs(data.config.contents or {}) do
		contents[#contents + 1] = {uniqueID = entry.uniqueID, amount = entry.amount}
	end

	local frame = vgui.Create("DFrame")
	PLUGIN.rationTerminal = frame
	frame:SetSize(560, 620)
	frame:Center()
	frame:SetTitle("Ration Station")
	frame:MakePopup()

	local enabled = frame:Add("DCheckBoxLabel")
	enabled:Dock(TOP)
	enabled:DockMargin(8, 8, 8, 4)
	enabled:SetText("Station enabled")
	enabled:SetValue(data.enabled)

	local stockLabel = frame:Add("DLabel")
	stockLabel:Dock(TOP)
	stockLabel:DockMargin(8, 4, 8, 4)
	stockLabel:SetWrap(true)
	stockLabel:SetAutoStretchVertical(true)

	local lines = {}

	for _, entry in ipairs(data.stock or {}) do
		lines[#lines + 1] = string.format("%s (%s): %s", ItemName(entry.uniqueID), entry.uniqueID, tostring(entry.amount))
	end

	stockLabel:SetText("Stock -- token float: " .. tostring(data.tokens or 0) .. "\n" .. table.concat(lines, "\n"))

	local list = frame:Add("DListView")
	list:Dock(TOP)
	list:DockMargin(8, 4, 8, 4)
	list:SetTall(150)
	list:AddColumn("Item")
	list:AddColumn("Amount")

	local function RebuildList()
		list:Clear()

		for index, entry in ipairs(contents) do
			list:AddLine(ItemName(entry.uniqueID) .. " (" .. entry.uniqueID .. ")", entry.amount).ixIndex = index
		end
	end

	RebuildList()

	local editor = frame:Add("DPanel")
	editor:Dock(TOP)
	editor:DockMargin(8, 4, 8, 4)
	editor:SetTall(96)
	editor.Paint = function() end

	local picker = editor:Add("DComboBox")
	picker:Dock(TOP)
	picker:DockMargin(0, 0, 0, 4)
	picker:SetValue("Stocked item...")

	for _, entry in ipairs(data.stock or {}) do
		picker:AddChoice(ItemName(entry.uniqueID) .. " (" .. entry.uniqueID .. ")", entry.uniqueID)
	end

	local uniqueEntry = editor:Add("DTextEntry")
	uniqueEntry:Dock(TOP)
	uniqueEntry:DockMargin(0, 0, 0, 4)
	uniqueEntry:SetPlaceholderText("...or an item ID")

	local amountWang = editor:Add("DNumberWang")
	amountWang:Dock(LEFT)
	amountWang:SetMinMax(1, 50)
	amountWang:SetDecimals(0)
	amountWang:SetValue(1)

	local addButton = editor:Add("DButton")
	addButton:Dock(LEFT)
	addButton:DockMargin(8, 0, 0, 0)
	addButton:SetText("Add / set amount")

	function addButton:DoClick()
		local typed = string.Trim(uniqueEntry:GetText())
		local _, picked = picker:GetSelected()
		local uniqueID = typed != "" and typed or picked
		local amount = math.Clamp(math.floor(amountWang:GetValue()), 1, 50)

		if (!uniqueID) then
			return
		end

		for _, entry in ipairs(contents) do
			if (entry.uniqueID == uniqueID) then
				entry.amount = amount
				RebuildList()
				return
			end
		end

		if (#contents < 6) then
			contents[#contents + 1] = {uniqueID = uniqueID, amount = amount}
			RebuildList()
		end
	end

	local removeButton = editor:Add("DButton")
	removeButton:Dock(LEFT)
	removeButton:DockMargin(8, 0, 0, 0)
	removeButton:SetText("Remove selected")

	function removeButton:DoClick()
		local line = list:GetSelectedLine() and list:GetLine(list:GetSelectedLine())

		if (line and line.ixIndex) then
			table.remove(contents, line.ixIndex)
			RebuildList()
		end
	end

	local function AmountRow(text, value, minimum, maximum)
		local row = frame:Add("DPanel")
		row:Dock(TOP)
		row:DockMargin(8, 4, 8, 0)
		row:SetTall(28)
		row.Paint = function() end

		local label = row:Add("DLabel")
		label:Dock(LEFT)
		label:SetWide(300)
		label:SetText(text)

		local wang = row:Add("DNumberWang")
		wang:Dock(LEFT)
		wang:SetMinMax(minimum, maximum)
		wang:SetDecimals(0)
		wang:SetValue(value)

		return wang
	end

	local tokensWang = AmountRow("Tokens per ration (from the station's float)", data.config.tokensPerRation or 0, 0, 500)
	local intervalWang = AmountRow("Interval seconds (0 = server default)", data.config.interval or 0, 0, 86400)

	local buttons = frame:Add("DPanel")
	buttons:Dock(BOTTOM)
	buttons:DockMargin(8, 8, 8, 8)
	buttons:SetTall(32)
	buttons.Paint = function() end

	local saveButton = buttons:Add("DButton")
	saveButton:Dock(LEFT)
	saveButton:SetText("Save")

	function saveButton:DoClick()
		netstream.Start("ixRationTerminalSet", {
			entity = entity,
			enabled = enabled:GetChecked(),
			contents = contents,
			tokensPerRation = math.floor(tokensWang:GetValue()),
			interval = math.floor(intervalWang:GetValue())
		})
	end

	local stockButton = buttons:Add("DButton")
	stockButton:Dock(LEFT)
	stockButton:DockMargin(8, 0, 0, 0)
	stockButton:SetText("Open stock")

	function stockButton:DoClick()
		netstream.Start("ixRationTerminalStock", entity)
		frame:Close()
	end

	local closeButton = buttons:Add("DButton")
	closeButton:Dock(RIGHT)
	closeButton:SetText("Close")

	function closeButton:DoClick()
		frame:Close()
	end
end)

-- Depot imports: the server sends what can be ordered and what it costs (recomputed there from
-- prices and the markup -- the client only shows it), one worldui row per good.
netstream.Hook("ixDepotOpen", function(data)
	if (!istable(data) or !IsValid(data.entity) or !istable(data.goods) or !ix.worldui) then
		return
	end

	local pad = data.entity
	local rows = {
		{label = "Next departure: " .. os.date("!%H:%M:%S", math.max((data.nextDeparture or 0) - os.time(), 0)) ..
			" -- " .. tostring(data.queued or 0) .. " ordered", heading = true}
	}

	for _, good in ipairs(data.goods) do
		rows[#rows + 1] = {
			label = ItemName(good.uniqueID) .. " x" .. tostring(good.amount),
			detail = tostring(good.price) .. " tokens (city safe)",
			uniqueID = good.uniqueID
		}
	end

	if (#data.goods == 0) then
		rows[#rows + 1] = {label = "Nothing can be imported.", enabled = false}
	end

	ix.worldui.Open({
		anchor = pad,
		title = "Depot Imports",
		rows = rows,
		name = "depotImports",
		OnSelect = function(_, row)
			if (row.uniqueID) then
				netstream.Start("ixDepotOrder", {entity = pad, uniqueID = row.uniqueID})
			end
		end
	})
end)

netstream.Hook("ixDepotResult", function(bSuccess, text)
	local interaction = ix.plugin.list.interaction

	if (interaction and interaction.PlayFeedbackSound) then
		interaction:PlayFeedbackSound(bSuccess and "complete" or "cancel")
	else
		surface.PlaySound(bSuccess and "buttons/button14.wav" or "buttons/button10.wav")
	end

	if (isstring(text) and text != "") then
		ix.util.Notify(text)
	end
end)

-- Sealing and unsealing a shipping crate are entity-menu options beside the crate; the choice
-- runs through ix.menu.NetworkChoice to the crate's OnOptionSelected, which validates again.
function PLUGIN:PopulateInteractionOptions(entity, client, options)
	if (!IsValid(entity) or entity:GetClass() != "ix_shipping_crate") then
		return
	end

	if (entity:GetSealed()) then
		options["Unseal Crate"] = function()
			return {action = "unseal"}
		end
	else
		options["Seal Crate"] = function()
			return {action = "seal"}
		end
	end
end
