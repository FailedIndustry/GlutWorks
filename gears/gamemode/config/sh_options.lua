
if (CLIENT) then
	gr.option.Add("animationScale", gr.type.number, 1, {
		category = "appearance", min = 0.3, max = 2, decimals = 1
	})

	gr.option.Add("24hourTime", gr.type.bool, false, {
		category = "appearance"
	})

	gr.option.Add("altLower", gr.type.bool, true, {
		category = "general"
	})

	gr.option.Add("alwaysShowBars", gr.type.bool, false, {
		category = "appearance"
	})

	gr.option.Add("minimalTooltips", gr.type.bool, false, {
		category = "appearance"
	})

	gr.option.Add("noticeDuration", gr.type.number, 8, {
		category = "appearance", min = 0.1, max = 20, decimals = 1
	})

	gr.option.Add("noticeMax", gr.type.number, 4, {
		category = "appearance", min = 1, max = 20
	})

	gr.option.Add("cheapBlur", gr.type.bool, false, {
		category = "performance"
	})

	gr.option.Add("disableAnimations", gr.type.bool, false, {
		category = "performance"
	})

	gr.option.Add("openBags", gr.type.bool, true, {
		category = "general"
	})

	gr.option.Add("showIntro", gr.type.bool, true, {
		category = "general"
	})

	gr.option.Add("escCloseMenu", gr.type.bool, false, {
		category = "general"
	})
end

gr.option.Add("language", gr.type.array, gr.config.language or "english", {
	category = "general",
	bNetworked = true,
	populate = function()
		local entries = {}

		for k, _ in SortedPairs(gr.lang.stored) do
			local name = gr.lang.names[k]
			local name2 = k:utf8sub(1, 1):utf8upper() .. k:utf8sub(2)

			if (name) then
				name = name .. " (" .. name2 .. ")"
			else
				name = name2
			end

			entries[k] = name
		end

		return entries
	end
})
