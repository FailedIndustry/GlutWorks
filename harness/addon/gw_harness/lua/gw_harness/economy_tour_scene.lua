-- Fixtures shared by the economy review tours. The harness runs in a disposable game session.
return function(client)
	local character = client:GetCharacter()
	local inventory = character:GetInventory()
	local position, angles = client:GetPos(), client:EyeAngles()
	local faction, team = character:GetFaction(), client:Team()
	local arriving = ix.plugin.list.arriving
	local arrival = arriving and arriving:GetState(character)
	local origin = game.GetMap() == "gm_construct" and Vector(400, 600, -143) or position
	local yaw = game.GetMap() == "gm_construct" and 0 or angles.y
	local heading = Angle(0, yaw, 0)
	local entities, timers, restore, counts = {}, {}, {}, {}
	local worldItems = {}
	for _, item in ipairs(ents.FindByClass("ix_item")) do
		worldItems[item] = true
	end

	if arrival then arriving:SetState(client, character, nil) end
	client:SetPos(origin)
	client:SetEyeAngles(heading)

	local scene = {}

	function scene:Restore(callback)
		restore[#restore + 1] = callback
	end

	function scene:Config(key, value)
		local before = ix.config.Get(key)
		ix.config.Set(key, value)
		self:Restore(function() ix.config.Set(key, before) end)
	end

	function scene:Role(value)
		character:SetFaction(value)
		client:SetTeam(value)
	end

	function scene:Watch(...)
		for _, id in ipairs({...}) do
			if counts[id] == nil then
				counts[id] = ix.stack.Count(inventory, id)
			end
		end
	end

	function scene:Give(id, amount)
		self:Watch(id)
		ix.stack.Give(inventory, id, amount)
	end

	function scene:Weapon(class, ammo)
		local hadWeapon, active = client:HasWeapon(class), client:GetActiveWeapon()
		local before = ammo and client:GetAmmoCount(ammo)
		client:Give(class, true)
		if ammo then client:GiveAmmo(100, ammo, true) end
		client:SelectWeapon(class)
		self:Restore(function()
			if not IsValid(client) then return end
			if not hadWeapon then client:StripWeapon(class) end
			if IsValid(active) then client:SelectWeapon(active:GetClass()) end
			if ammo then client:SetAmmo(before, ammo) end
		end)
	end

	function scene:When(condition, action)
		local name = "gwEconomyTour" .. client:EntIndex() .. "_" .. (#timers + 1)
		timers[#timers + 1] = name
		timer.Create(name, 0.2, 0, function()
			if not IsValid(client) or client:GetCharacter() ~= character then
				timer.Remove(name)
			elseif condition() then
				timer.Remove(name)
				action()
			end
		end)
	end

	function scene:Spawn(class, forward, right, height)
		local entity = ents.Create(class)
		entity:SetPos(origin + heading:Forward() * forward + heading:Right() * (right or 0) + Vector(0, 0, height or 1))
		entity:SetAngles(Angle(0, yaw + 180, 0))
		entity:Spawn()
		entities[#entities + 1] = entity
		return entity
	end

	function scene:Aim(entity, point)
		client:SetEyeAngles(((point or entity:WorldSpaceCenter()) - client:GetShootPos()):Angle())
	end

	function scene:Stock(entity, goods, getInventory)
		getInventory = getInventory or entity.GetInventory
		self:When(function()
			local stock = IsValid(entity) and getInventory(entity)
			return stock and stock:GetID() > 0
		end, function()
			for id, count in pairs(goods) do ix.stack.Give(getInventory(entity), id, count) end
		end)
	end

	function scene:Cleanup()
		for _, name in ipairs(timers) do timer.Remove(name) end
		for _, entity in ipairs(entities) do
			if IsValid(entity) then entity:Remove() end
		end
		for _, entity in ipairs(ents.FindByClass("ix_item")) do
			if not worldItems[entity] and entity:GetPos():DistToSqr(origin) < 400 ^ 2 then
				local item = ix.stack.FromEntity(entity)
				if item and counts[item.uniqueID] ~= nil then
					entity:Remove()
				end
			end
		end
		for id, before in pairs(counts) do
			local delta = ix.stack.Count(inventory, id) - before
			if delta > 0 then ix.stack.Take(inventory, id, delta) end
			if delta < 0 then ix.stack.Give(inventory, id, -delta) end
		end
		for index = #restore, 1, -1 do restore[index]() end
		character:SetFaction(faction)
		if IsValid(client) then
			client:SetTeam(team)
			if arrival then arriving:SetState(client, character, arrival) end
			client:SetPos(position)
			client:SetEyeAngles(angles)
		end
	end

	return scene
end
