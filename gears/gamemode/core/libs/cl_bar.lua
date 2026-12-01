
gr.bar = gr.bar or {}
gr.bar.list = {}
gr.bar.delta = gr.bar.delta or {}
gr.bar.actionText = ""
gr.bar.actionStart = 0
gr.bar.actionEnd = 0
gr.bar.totalHeight = 0

-- luacheck: globals BAR_HEIGHT
BAR_HEIGHT = 10

function gr.bar.Get(identifier)
	for _, v in ipairs(gr.bar.list) do
		if (v.identifier == identifier) then
			return v
		end
	end
end

function gr.bar.Remove(identifier)
	local bar = gr.bar.Get(identifier)

	if (bar) then
		table.remove(gr.bar.list, bar.index)

		if (IsValid(gr.gui.bars)) then
			gr.gui.bars:RemoveBar(bar.panel)
		end
	end
end

function gr.bar.Add(getValue, color, priority, identifier)
	if (identifier) then
		gr.bar.Remove(identifier)
	end

	local index = #gr.bar.list + 1

	color = color or Color(math.random(150, 255), math.random(150, 255), math.random(150, 255))
	priority = priority or index

	gr.bar.list[index] = {
		index = index,
		color = color,
		priority = priority,
		GetValue = getValue,
		identifier = identifier,
		panel = IsValid(gr.gui.bars) and gr.gui.bars:AddBar(index, color, priority)
	}

	return priority
end

local gradientD = gr.util.GetMaterial("vgui/gradient-d")

local TEXT_COLOR = Color(240, 240, 240)
local SHADOW_COLOR = Color(20, 20, 20)

function gr.bar.DrawAction()
	local start, finish = gr.bar.actionStart, gr.bar.actionEnd
	local curTime = CurTime()
	local scrW, scrH = ScrW(), ScrH()

	if (finish > curTime) then
		local fraction = 1 - math.TimeFraction(start, finish, curTime)
		local alpha = fraction * 255

		if (alpha > 0) then
			local w, h = scrW * 0.35, 28
			local x, y = (scrW * 0.5) - (w * 0.5), (scrH * 0.725) - (h * 0.5)

			gr.util.DrawBlurAt(x, y, w, h)

			surface.SetDrawColor(35, 35, 35, 100)
			surface.DrawRect(x, y, w, h)

			surface.SetDrawColor(0, 0, 0, 120)
			surface.DrawOutlinedRect(x, y, w, h)

			surface.SetDrawColor(gr.config.Get("color"))
			surface.DrawRect(x + 4, y + 4, math.max(w * fraction, 8) - 8, h - 8)

			surface.SetDrawColor(200, 200, 200, 20)
			surface.SetMaterial(gradientD)
			surface.DrawTexturedRect(x + 4, y + 4, math.max(w * fraction, 8) - 8, h - 8)

			draw.SimpleText(gr.bar.actionText, "grMediumFont", x + 2, y - 22, SHADOW_COLOR)
			draw.SimpleText(gr.bar.actionText, "grMediumFont", x, y - 24, TEXT_COLOR)
		end
	end
end

do
	gr.bar.Add(function()
		return math.max(LocalPlayer():Health() / LocalPlayer():GetMaxHealth(), 0)
	end, Color(200, 50, 40), nil, "health")

	gr.bar.Add(function()
		return math.min(LocalPlayer():Armor() / 100, 1)
	end, Color(30, 70, 180), nil, "armor")
end

net.Receive("grActionBar", function()
	local start, finish = net.ReadFloat(), net.ReadFloat()
	local text = net.ReadString()

	if (text:sub(1, 1) == "@") then
		text = L2(text:sub(2)) or text
	end

	gr.bar.actionStart = start
	gr.bar.actionEnd = finish
	gr.bar.actionText = text:utf8upper()
end)

net.Receive("grActionBarReset", function()
	gr.bar.actionStart = 0
	gr.bar.actionEnd = 0
	gr.bar.actionText = ""
end)
