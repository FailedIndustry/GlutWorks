
gr.currency.symbol = ""
gr.currency.singular = "token"
gr.currency.plural = "tokens"

gr.config.SetDefault("scoreboardRecognition", true)
gr.config.SetDefault("music", "music/hl2_song19.mp3")
gr.config.SetDefault("maxAttributes", 60)

gr.config.Add("rationTokens", 20, "The amount of tokens that a person will get from a ration", nil, {
	data = {min = 0, max = 1000},
	category = "economy"
})

gr.config.Add("rationInterval", 300, "How long a person needs to wait in seconds to get their next ration", nil, {
	data = {min = 0, max = 86400},
	category = "economy"
})
