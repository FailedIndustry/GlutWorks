local PLUGIN = PLUGIN

-- The bays staff have placed: where each stands, saved with the map.
function PLUGIN:SaveBays()
	local saved = {}

	for _, bay in ipairs(ents.FindByClass("ix_monitor_bay")) do
		if (!bay:IsMarkedForDeletion()) then
			saved[#saved + 1] = {pos = bay:GetPos(), ang = bay:GetAngles()}
		end
	end

	self:SetData(saved)
end

function PLUGIN:SaveData()
	self:SaveBays()
end

function PLUGIN:LoadData()
	for _, place in ipairs(self:GetData() or {}) do
		if (istable(place) and isvector(place.pos) and isangle(place.ang)) then
			local bay = ents.Create("ix_monitor_bay")

			bay:SetPos(place.pos)
			bay:SetAngles(place.ang)
			bay:Spawn()
		end
	end
end

-- staff move a bay with the physics gun: where they let go is where it stays
function PLUGIN:PhysgunDrop(client, entity)
	if (entity:GetClass() == "ix_monitor_bay") then
		self:SaveBays()
	end
end
