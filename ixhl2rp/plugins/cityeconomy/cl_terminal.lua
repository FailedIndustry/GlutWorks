local PLUGIN = PLUGIN

-- The ration station operator terminal and the depot import panel. The terminal is a Combine
-- terminal -- the documented screen-UI exception -- drawn the way the handheld datapad draws
-- its screen (datapad/cl_display.lua): a hand-painted amber field-terminal display with its own
-- hit areas, not Derma controls. Only an operator the server sent it to ever sees it, and every
-- value it sends back is validated again server-side (sv_ration.lua). The depot's imports are
-- a short list of choices, so they go on gr.worldui beside the pad like any other list.

local W, H = 1024, 610
local colors = gr.body and gr.body.COLORS or {}
local amber = colors.amber or Color(240, 179, 89)
local bright, faint = Color(255, 218, 148), Color(177, 145, 92)
local ink, grid, glaze = Color(22, 22, 17), Color(83, 70, 43), Color(55, 48, 32)
local harm = colors.harm or Color(255, 111, 92)

for id, size in pairs({tiny = 15, mono = 19, row = 21, title = 36}) do
	surface.CreateFont("grRationTerm" .. id, {font = id == "title" and "Roboto" or "DejaVu Sans Mono",
		size = size, weight = id == "title" and 800 or 550, antialias = true, extended = true})
end

local function box(x, y, w, h, c)
	surface.SetDrawColor(c)
	surface.DrawRect(x, y, w, h)
end

local function line(x, y, x2, y2, c)
	surface.SetDrawColor(c)
	surface.DrawLine(x, y, x2, y2)
end

local function txt(text, x, y, font, color, align)
	draw.SimpleText(text, "grRationTerm" .. (font or "mono"), x, y, color or amber, align or TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
end

local function fit(text, px, font)
	surface.SetFont("grRationTerm" .. (font or "mono"))
	if (surface.GetTextSize(text) <= px) then return text end
	local n = text:utf8len()
	while (n > 0 and surface.GetTextSize(text:utf8sub(1, n) .. "...") > px) do n = n - 1 end
	return text:utf8sub(1, n) .. "..."
end

local function inside(s, x, y, w, h)
	return s.mx >= x and s.mx < x + w and s.my >= y and s.my < y + h
end

local function hit(s, id, x, y, w, h, click)
	local area = {id = id, click = click, x = x, y = y, w = w, h = h}
	s.hits[#s.hits + 1] = area
	if (inside(s, x, y, w, h)) then
		s.hot = area
		return true
	end
end

local function button(s, label, x, y, w, action, selected)
	local hover = hit(s, label .. x .. y, x, y, w, 29, action)
	box(x, y, w, 29, selected and amber or hover and grid or glaze)
	if (!selected) then line(x, y + 28, x + w, y + 28, hover and bright or grid) end
	txt(label, x + w / 2, y + 14, "tiny", selected and ink or hover and bright or amber, TEXT_ALIGN_CENTER)
end

-- The datapad's casing, in its Combine colours: this terminal is Combine furniture.
local function chassis()
	draw.RoundedBox(24, -30, -30, W + 60, H + 72, Color(24, 26, 24))
	draw.RoundedBox(21, -30, -36, W + 60, H + 72, Color(82, 91, 90))
	draw.RoundedBox(18, -27, -33, W + 54, H + 65, Color(53, 62, 62))
	draw.RoundedBox(11, -8, -8, W + 16, H + 16, Color(11, 12, 10))
	box(0, 0, W, H, ink)
	for _, x in ipairs({-17, W + 17}) do
		for _, y in ipairs({-21, H + 18}) do
			draw.RoundedBox(5, x - 5, y - 5, 10, 10, Color(36, 37, 31))
			line(x - 3, y + 2, x + 3, y - 2, faint)
		end
	end
	txt("CIVIL PROTECTION   /   RATION STATION", 12, -21, "tiny", Color(207, 205, 174))
	txt("17-C", W - 12, -21, "tiny", Color(207, 205, 174), TEXT_ALIGN_RIGHT)
	for i = 0, 9 do box(W - 124 + i * 12, H + 14, 7, 5, Color(37, 39, 32)) end
	box(9, H + 14, 16, 4, amber)
end

local function ItemName(uniqueID)
	local itemTable = ix.item.list[uniqueID]

	return itemTable and L(itemTable.name) or uniqueID
end

local function Close(s)
	if (PLUGIN.rationScreen == s) then
		PLUGIN.rationScreen = nil
	end

	if (IsValid(s.entry)) then s.entry:Remove() end
	if (IsValid(s.panel)) then s.panel:Remove() end
	surface.PlaySound("buttons/lightswitch2.wav")
end

-- Typed input rides on a hidden text entry, as the datapad's filter does: the screen itself is
-- painted, so what is being typed is drawn in its field while the entry only holds the keys.
local function StartEdit(s, key, initial, commit)
	if (IsValid(s.entry)) then s.entry:Remove() end

	s.edit = {key = key, text = initial, commit = commit}

	local entry = s.panel:Add("DTextEntry")
	s.entry = entry
	entry:SetPos(0, 0)
	entry:SetSize(1, 1)
	entry:SetAlpha(0)
	entry:MakePopup()
	entry:SetText(initial)
	entry:RequestFocus()
	entry:SelectAllText(true)
	entry.OnChange = function()
		if (s.edit) then s.edit.text = entry:GetValue():sub(1, 64) end
	end
	entry.OnEnter = function()
		local edit = s.edit
		s.edit = nil
		entry:Remove()
		if (IsValid(s.panel)) then s.panel:RequestFocus() end
		if (edit and edit.commit) then edit.commit(edit.text) end
	end
	entry.OnKeyCodeTyped = function(_, keyCode)
		if (keyCode == KEY_ESCAPE or keyCode == KEY_TAB) then
			s.edit = nil
			entry:Remove()
			if (IsValid(s.panel)) then s.panel:RequestFocus() end
			return true
		end
	end
end

local function EditNumber(s, key, value, minimum, maximum, apply)
	StartEdit(s, key, tostring(value), function(text)
		local number = tonumber(text)

		if (number) then
			apply(math.Clamp(math.floor(number), minimum, maximum))
			s.dirty = true
		end
	end)
end

-- A tappable number: the value in a glazed field, or what is being typed into it.
local function NumberField(s, key, value, x, y, w, minimum, maximum, apply)
	local editing = s.edit and s.edit.key == key
	local hover = hit(s, key, x, y, w, 29, function()
		EditNumber(s, key, value, minimum, maximum, apply)
	end)

	box(x, y, w, 29, editing and amber or glaze)
	line(x, y + 28, x + w, y + 28, editing and amber or hover and bright or grid)
	txt(editing and (s.edit.text .. "_") or tostring(value), x + w / 2, y + 14, "mono",
		editing and ink or bright, TEXT_ALIGN_CENTER)
end

local function ContentsIndex(s, uniqueID)
	for index, entry in ipairs(s.contents) do
		if (entry.uniqueID == uniqueID) then return index end
	end
end

local function AddGood(s, uniqueID)
	if (!isstring(uniqueID) or uniqueID == "") then return end

	if (!ix.item.list[uniqueID]) then
		s.notice, s.noticeColor = "No such item: " .. uniqueID, harm
		return
	end

	if (ContentsIndex(s, uniqueID)) then
		s.notice, s.noticeColor = ItemName(uniqueID) .. " is already in the ration.", bright
		return
	end

	if (#s.contents >= 6) then
		s.notice, s.noticeColor = "A ration holds at most 6 kinds of item.", harm
		return
	end

	s.contents[#s.contents + 1] = {uniqueID = uniqueID, amount = 1}
	s.dirty = true
	s.notice, s.noticeColor = nil, nil
end

local function Save(s)
	netstream.Start("grRationTerminalSet", {
		entity = s.entity,
		enabled = s.enabled,
		contents = s.contents,
		tokensPerRation = s.tokensPerRation,
		interval = s.interval
	})
	s.notice, s.noticeColor = "Saving...", faint
end

local function DrawScreen(s)
	s.hot, s.hoverZone, s.hits = nil, nil, {}
	chassis()
	txt("RATION STATION", 26, 34, "tiny", faint)
	txt("Operator Terminal", 24, 71, "title", bright)
	txt("UNIT 17-C    /    TOKEN FLOAT " .. tostring(s.tokens), W - 27, 33, "tiny", faint, TEXT_ALIGN_RIGHT)
	button(s, "Open stock", 672, 57, 106, function()
		netstream.Start("grRationTerminalStock", s.entity)
		Close(s)
	end)
	button(s, "Save", 785, 57, 106, function() Save(s) end, s.dirty)
	button(s, "Close", 900, 57, 96, function() Close(s) end)
	line(24, 101, 997, 101, grid)

	-- The station itself, and what one ration holds.
	local x, w = 24, 596
	txt("STATION", x + 8, 121, "tiny", faint)
	button(s, s.enabled and "Enabled" or "Disabled", x, 132, 180, function()
		s.enabled = !s.enabled
		s.dirty = true
	end, s.enabled)
	txt(s.enabled and "Dispensing rations" or "Offline for citizens", x + 196, 146, "mono", s.enabled and amber or faint)

	line(x, 180, x + w, 180, grid)
	txt("RATION CONTENTS", x + 8, 195, "tiny", faint)
	txt(#s.contents .. " / 6", x + w - 8, 195, "tiny", faint, TEXT_ALIGN_RIGHT)

	if (#s.contents == 0) then
		txt("No contents -- the station cannot dispense.", x + 12, 232, "row", harm)
	end

	for index, entry in ipairs(s.contents) do
		local top = 208 + (index - 1) * 36

		if (inside(s, x, top, w, 34)) then box(x, top + 1, w, 32, glaze) end

		txt(fit(ItemName(entry.uniqueID), 250, "row"), x + 12, top + 17, "row", amber)
		txt(fit(entry.uniqueID, 150, "tiny"), x + 270, top + 17, "tiny", faint)
		button(s, "-", x + w - 248, top + 3, 32, function()
			entry.amount = math.max(1, entry.amount - 1)
			s.dirty = true
		end)
		NumberField(s, "amount" .. index, entry.amount, x + w - 210, top + 3, 56, 1, 50, function(value)
			entry.amount = value
		end)
		button(s, "+", x + w - 148, top + 3, 32, function()
			entry.amount = math.min(50, entry.amount + 1)
			s.dirty = true
		end)
		button(s, "Remove", x + w - 108, top + 3, 100, function()
			table.remove(s.contents, index)
			s.dirty = true
		end)
	end

	line(x, 432, x + w, 432, grid)
	txt("ADD FROM STOCK", x + 8, 447, "tiny", faint)

	local candidates = {}

	for _, entry in ipairs(s.stock) do
		if (!ContentsIndex(s, entry.uniqueID)) then candidates[#candidates + 1] = entry end
	end

	if (inside(s, x, 458, w, 70)) then s.hoverZone = "add" end

	local addOffset = math.Clamp(s.scrollAdd or 0, 0, math.max(0, #candidates - 2))
	s.scrollAdd = addOffset

	if (#candidates == 0) then
		txt(#s.stock == 0 and "Nothing stocked yet." or "Everything stocked is in the ration.", x + 12, 476, "row", faint)
	end

	for n = addOffset + 1, math.min(addOffset + 2, #candidates) do
		local entry, top = candidates[n], 458 + (n - addOffset - 1) * 34
		local hover = hit(s, "add" .. entry.uniqueID, x, top, w, 32, function() AddGood(s, entry.uniqueID) end)

		if (hover) then box(x, top + 1, w, 30, glaze) end

		txt(fit(ItemName(entry.uniqueID), 380, "row"), x + 12, top + 16, "row", hover and bright or amber)
		txt("on hand " .. tostring(entry.amount), x + w - 10, top + 16, "mono", faint, TEXT_ALIGN_RIGHT)
	end

	if (#candidates > 2) then
		local thumb = 68 * 2 / #candidates
		box(x + w - 3, 458 + (68 - thumb) * addOffset / (#candidates - 2), 3, thumb, faint)
	end

	-- Anything by ID, stocked or not, for a station being set up before its first crates arrive.
	local editingID = s.edit and s.edit.key == "itemid"
	local hoverID = hit(s, "itemid", x, 532, 384, 29, function()
		StartEdit(s, "itemid", s.pendingID or "", function(text)
			s.pendingID = string.Trim(text)
		end)
	end)

	box(x, 532, 384, 29, editingID and amber or glaze)
	line(x, 560, x + 384, 560, editingID and amber or hoverID and bright or grid)
	txt(editingID and (s.edit.text .. "_") or (s.pendingID and s.pendingID != "" and s.pendingID or "Item ID..."),
		x + 10, 546, "mono", editingID and ink or (s.pendingID and s.pendingID != "" and bright or faint))
	button(s, "Add item", x + 396, 532, 110, function()
		AddGood(s, s.pendingID)
		s.pendingID = nil
	end)

	-- What the station holds, and the allowance it pays out of that float.
	local rx, rw = 648, 352
	line(rx - 14, 116, rx - 14, 560, grid)
	txt("STOCK ON HAND", rx + 8, 121, "tiny", faint)
	txt("Token float", rx + 12, 146, "mono", amber)
	txt(tostring(s.tokens), rx + rw - 10, 146, "mono", bright, TEXT_ALIGN_RIGHT)

	if (inside(s, rx, 162, rw, 210)) then s.hoverZone = "stock" end

	local stockOffset = math.Clamp(s.scrollStock or 0, 0, math.max(0, #s.stock - 7))
	s.scrollStock = stockOffset

	if (#s.stock == 0) then
		txt("Empty", rx + 12, 182, "row", faint)
	end

	for n = stockOffset + 1, math.min(stockOffset + 7, #s.stock) do
		local entry, top = s.stock[n], 162 + (n - stockOffset - 1) * 30
		local inRation = ContentsIndex(s, entry.uniqueID) != nil

		txt(fit(ItemName(entry.uniqueID), 238, "row"), rx + 12, top + 15, "row", inRation and amber or faint)
		txt(tostring(entry.amount), rx + rw - 10, top + 15, "mono", inRation and bright or faint, TEXT_ALIGN_RIGHT)
	end

	if (#s.stock > 7) then
		local thumb = 210 * 7 / #s.stock
		box(rx + rw - 3, 162 + (210 - thumb) * stockOffset / (#s.stock - 7), 3, thumb, faint)
	end

	line(rx, 392, rx + rw, 392, grid)
	txt("ALLOWANCE", rx + 8, 407, "tiny", faint)
	txt("Tokens per ration", rx + 8, 430, "tiny", faint)

	local function Steppers(key, value, y, small, big, minimum, maximum, apply)
		button(s, "-" .. big, rx, y, 52, function()
			apply(math.Clamp(value - big, minimum, maximum))
			s.dirty = true
		end)
		button(s, "-" .. small, rx + 58, y, 44, function()
			apply(math.Clamp(value - small, minimum, maximum))
			s.dirty = true
		end)
		NumberField(s, key, value, rx + 108, y, 100, minimum, maximum, apply)
		button(s, "+" .. small, rx + 214, y, 44, function()
			apply(math.Clamp(value + small, minimum, maximum))
			s.dirty = true
		end)
		button(s, "+" .. big, rx + 264, y, 52, function()
			apply(math.Clamp(value + big, minimum, maximum))
			s.dirty = true
		end)
	end

	Steppers("tokens", s.tokensPerRation, 440, 1, 10, 0, 500, function(value) s.tokensPerRation = value end)
	txt("Interval seconds (0 = server default)", rx + 8, 494, "tiny", faint)
	Steppers("interval", s.interval, 504, 5, 60, 0, 86400, function(value) s.interval = value end)
	txt("Tap a number to type it.", rx + 8, 548, "tiny", faint)

	line(24, 568, 997, 568, grid)
	txt(fit(s.notice or (s.dirty and "Unsaved changes" or "Settings as saved on the station"), 696, "tiny"),
		26, 589, "tiny", s.notice and s.noticeColor or s.dirty and bright or faint)
	txt(os.date("%H:%M") .. "    /    LINK ACTIVE", 996, 589, "tiny", faint, TEXT_ALIGN_RIGHT)
end

local function Pointer(s)
	if (!IsValid(s.panel) or !s.scale) then return end

	local mx, my = s.panel:CursorPos()
	s.mx, s.my = (mx - s.ox) / s.scale, (my - s.oy) / s.scale
end

local function HitAt(s)
	Pointer(s)

	for i = #s.hits, 1, -1 do
		local area = s.hits[i]

		if (inside(s, area.x, area.y, area.w, area.h)) then return area end
	end
end

netstream.Hook("grRationTerminalOpen", function(data)
	if (!istable(data) or !IsValid(data.entity) or !istable(data.config)) then
		return
	end

	if (PLUGIN.rationScreen) then
		local old = PLUGIN.rationScreen
		PLUGIN.rationScreen = nil
		if (IsValid(old.entry)) then old.entry:Remove() end
		if (IsValid(old.panel)) then old.panel:Remove() end
	end

	-- The contents being edited, copied out of what the server sent; the server re-validates
	-- the whole list when it comes back, so this side only keeps it presentable.
	local s = {
		entity = data.entity,
		enabled = data.enabled == true,
		contents = {},
		tokensPerRation = math.Clamp(math.floor(tonumber(data.config.tokensPerRation) or 0), 0, 500),
		interval = math.Clamp(math.floor(tonumber(data.config.interval) or 0), 0, 86400),
		stock = istable(data.stock) and data.stock or {},
		tokens = tonumber(data.tokens) or 0,
		hits = {}, mx = -1, my = -1, scrollStock = 0, scrollAdd = 0
	}

	for _, entry in ipairs(data.config.contents or {}) do
		s.contents[#s.contents + 1] = {uniqueID = entry.uniqueID, amount = entry.amount}
	end

	table.SortByMember(s.stock, "uniqueID", true)
	PLUGIN.rationScreen = s
	surface.PlaySound("buttons/button14.wav")

	local panel = vgui.Create("DPanel")
	s.panel = panel
	PLUGIN.rationTerminal = panel
	panel:SetSize(ScrW(), ScrH())
	panel:SetPaintBackground(false)
	panel:MakePopup()
	panel:SetCursor("arrow")

	panel.Paint = function(_, w, h)
		surface.SetDrawColor(0, 0, 0, 160)
		surface.DrawRect(0, 0, w, h)

		local scale = math.min(w / (W + 80), h / (H + 110), 1.5)
		s.scale = scale
		s.ox, s.oy = (w - W * scale) / 2, (h - H * scale) / 2
		Pointer(s)

		local matrix = Matrix()
		matrix:Translate(Vector(s.ox, s.oy, 0))
		matrix:Scale(Vector(scale, scale, 1))

		-- the casing is drawn around the canvas, in negative coordinates the panel would clip
		local clipping = surface.DisableClipping(true)
		cam.PushModelMatrix(matrix)
			DrawScreen(s)
		cam.PopModelMatrix()
		surface.DisableClipping(clipping)
	end

	panel.Think = function()
		if (!IsValid(s.entity)) then Close(s) end
	end

	panel.OnMousePressed = function(_, code)
		if (code == MOUSE_RIGHT) then
			Close(s)
		elseif (code == MOUSE_LEFT) then
			if (IsValid(s.entry)) then s.entry:OnEnter() end
			s.pressed = HitAt(s)
			panel:MouseCapture(true)
		end
	end

	panel.OnMouseReleased = function(_, code)
		if (code != MOUSE_LEFT) then return end

		panel:MouseCapture(false)

		local area, pressed = HitAt(s), s.pressed
		s.pressed = nil

		if (pressed and area and area.id == pressed.id and area.click) then
			surface.PlaySound("buttons/button14.wav")
			area.click()
		end
	end

	panel.OnMouseWheeled = function(_, delta)
		if (s.hoverZone == "stock") then
			s.scrollStock = math.max(0, (s.scrollStock or 0) - delta)
		elseif (s.hoverZone == "add") then
			s.scrollAdd = math.max(0, (s.scrollAdd or 0) - delta)
		end

		return true
	end

	panel.OnKeyCodePressed = function(_, key)
		if (key == KEY_ESCAPE) then Close(s) end
	end

	panel.OnRemove = function()
		if (PLUGIN.rationTerminal == panel) then PLUGIN.rationTerminal = nil end
		if (PLUGIN.rationScreen == s) then PLUGIN.rationScreen = nil end
	end
end)

-- Depot imports: the server sends what can be ordered and what it costs (recomputed there from
-- prices and the markup -- the client only shows it), one worldui row per good.
netstream.Hook("grDepotOpen", function(data)
	if (!istable(data) or !IsValid(data.entity) or !istable(data.goods) or !gr.worldui) then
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

	gr.worldui.Open({
		anchor = pad,
		title = "Depot Imports",
		rows = rows,
		name = "depotImports",
		OnSelect = function(_, row)
			if (row.uniqueID) then
				netstream.Start("grDepotOrder", {entity = pad, uniqueID = row.uniqueID})
			end
		end
	})
end)

netstream.Hook("grDepotResult", function(bSuccess, text)
	local interaction = ix.plugin.list.interaction

	if (interaction and interaction.PlayFeedbackSound) then
		interaction:PlayFeedbackSound(bSuccess and "complete" or "cancel")
	else
		surface.PlaySound(bSuccess and "buttons/button14.wav" or "buttons/button10.wav")
	end

	if (isstring(text) and text != "") then
		gr.util.Notify(text)
	end
end)

-- Off-map trade cache: a worldui panel beside the cache showing what it buys from the player's
-- pockets (paid out of this cache's physical tokens) and what it sells back into the cache.
local function SortedKeys(tbl)
	local keys = {}

	for uniqueID in pairs(tbl or {}) do
		keys[#keys + 1] = uniqueID
	end

	table.sort(keys, function(a, b)
		return ItemName(a):lower() < ItemName(b):lower()
	end)

	return keys
end

local function TradeUnit(uniqueID)
	return gr.stack and gr.stack.IsStackable(uniqueID) and gr.stack.GetTradeAmount(uniqueID) or 1
end

local function TradeLabel(uniqueID)
	local itemTable = ix.item.list[uniqueID]
	local name = ItemName(uniqueID)

	if (!itemTable or !gr.stack or !gr.stack.IsStackable(itemTable)) then
		return name
	end

	local unit = gr.stack.GetTradeAmount(uniqueID)
	local label = gr.stack.Format(itemTable, unit)

	return name .. " (" .. label .. ")"
end

local function RowsSignature(rows)
	local parts = {}

	for _, row in ipairs(rows) do
		parts[#parts + 1] = table.concat({
			tostring(row.label or ""),
			tostring(row.detail or ""),
			row.dim and "d" or "",
			row.enabled == false and "x" or "",
			row.heading and "h" or ""
		}, "|")
	end

	return table.concat(parts, "\n")
end

function PLUGIN:BuildTraderRows()
	local client = LocalPlayer()
	local character = IsValid(client) and client:GetCharacter()
	local inventory = character and character:GetInventory()
	local funds = self.traderFunds or 0
	local rows = {}

	rows[#rows + 1] = {label = "Sell to cache (" .. tostring(funds) .. " tokens in cache)", heading = true}

	local sales = 0

	for _, uniqueID in ipairs(SortedKeys(self.traderBuy)) do
		local unit = TradeUnit(uniqueID)
		local held = inventory and gr.stack and gr.stack.Count(inventory, uniqueID) or 0

		if (!ix.item.list[uniqueID] or held < unit) then
			continue
		end

		local amount = math.floor(self.traderBuy[uniqueID] * unit)

		sales = sales + 1
		rows[#rows + 1] = {
			label = TradeLabel(uniqueID),
			detail = "pays " .. tostring(amount),
			dim = funds < amount,
			action = "traderSell",
			uniqueID = uniqueID
		}
	end

	if (sales == 0) then
		rows[#rows + 1] = {label = "Nothing the cache wants", enabled = false}
	end

	rows[#rows + 1] = {label = "Buy from cache", heading = true}

	for _, uniqueID in ipairs(SortedKeys(self.traderSell)) do
		if (!ix.item.list[uniqueID]) then
			continue
		end

		local unit = TradeUnit(uniqueID)
		local amount = math.floor(self.traderSell[uniqueID] * unit)

		rows[#rows + 1] = {
			label = TradeLabel(uniqueID),
			detail = "costs " .. tostring(amount),
			dim = character != nil and !character:HasMoney(amount),
			action = "traderBuy",
			uniqueID = uniqueID
		}
	end

	return rows
end

function PLUGIN:GetTraderPanel()
	local panel = self.traderPanel

	if (panel and panel:IsOpen()) then
		return panel
	end
end

function PLUGIN:ChooseTrader(row)
	local panel = self:GetTraderPanel()

	if (!panel or !IsValid(panel.traderCache) or (self.nextTraderTrade or 0) > RealTime() or !row.uniqueID) then
		return
	end

	self.nextTraderTrade = RealTime() + self.traderRequestInterval

	netstream.Start(row.action == "traderSell" and "grTraderSell" or "grTraderBuy", {
		entity = panel.traderCache,
		uniqueID = row.uniqueID
	})
end

function PLUGIN:OpenTraderPanel(cache)
	if (!IsValid(cache) or !gr.worldui) then
		return
	end

	local rows = self:BuildTraderRows()
	local panel = gr.worldui.Open({
		anchor = cache,
		title = "Trade Cache",
		rows = rows,
		name = "tradeCache",
		bKeepOpen = true,
		maxRows = self.traderPanelRows,
		reach = self.reach,
		OnSelect = function(_, row)
			self:ChooseTrader(row)
		end
	})

	if (panel) then
		panel.traderCache = cache
		panel.traderSignature = RowsSignature(rows)
		panel.traderRefresh = RealTime() + self.traderPanelRefresh
		self.traderPanel = panel
	end

	return panel
end

function PLUGIN:RefreshTraderPanel(bNow)
	local panel = self:GetTraderPanel()

	if (!panel or (!bNow and RealTime() < panel.traderRefresh) or !IsValid(panel.traderCache)) then
		return
	end

	panel.traderRefresh = RealTime() + self.traderPanelRefresh

	local rows = self:BuildTraderRows()
	local signature = RowsSignature(rows)

	if (signature != panel.traderSignature) then
		panel.traderSignature = signature
		panel:SetRows(rows)
	end
end

function PLUGIN:Think()
	if (self.traderPanel) then
		self:RefreshTraderPanel()
	end
end

netstream.Hook("grTraderOpen", function(data)
	if (!istable(data) or !IsValid(data.entity)) then
		return
	end

	PLUGIN.traderFunds = math.max(math.floor(tonumber(data.funds) or 0), 0)
	PLUGIN:OpenTraderPanel(data.entity)
end)

netstream.Hook("grTraderState", function(data)
	if (!istable(data)) then
		return
	end

	PLUGIN.traderFunds = math.max(math.floor(tonumber(data.funds) or 0), 0)
	PLUGIN:RefreshTraderPanel(true)
end)

netstream.Hook("grTraderResult", function(bSuccess, text)
	local interaction = ix.plugin.list.interaction

	if (interaction and interaction.PlayFeedbackSound) then
		interaction:PlayFeedbackSound(bSuccess and "complete" or "cancel")
	else
		surface.PlaySound(bSuccess and "buttons/button14.wav" or "buttons/button10.wav")
	end

	if (isstring(text) and text != "") then
		gr.util.Notify(text)
	end
end)

-- Sealing and unsealing a shipping crate, and staff stock access on a trade cache, are
-- entity-menu options beside the entity; each choice runs through ix.menu.NetworkChoice to
-- the entity's OnOptionSelected, which validates again server-side.
function PLUGIN:PopulateInteractionOptions(entity, client, options)
	if (!IsValid(entity)) then
		return
	end

	local class = entity:GetClass()

	if (class == "gr_shipping_crate") then
		if (entity:GetSealed()) then
			options["Unseal Crate"] = function()
				return {action = "unseal"}
			end
		else
			options["Seal Crate"] = function()
				return {action = "seal"}
			end
		end
	elseif (class == "gr_trade_cache" and IsValid(client) and client:IsAdmin()) then
		options["Open Stock"] = function()
			return {action = "stock"}
		end
	end
end
