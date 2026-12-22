local PLUGIN = PLUGIN

function PLUGIN:SaveData()
	gr.station.Save()
end

function PLUGIN:LoadData()
	gr.station.Load()
end
