local network = ix.network

-- Card readers: Combine locks and forcefields open to a card, not to a uniform. A reader asks for no PIN (a
-- door is opened in passing): it takes the best live card you carry, so a stolen unit's card opens what
-- theirs did until it's revoked, and a revoked or held card that would have opened it raises the alarm.

-- What a reader that works the regime's barriers needs: a Combine lock opened or shut, a forcefield set.
network.barrierClearance = network.UNIT

--- Reads the cards a player carries at a reader that needs `required` clearance. Returns whether it reads,
-- the card it read ({item, card, record}; when refused, the dead one if that's why), and why not: "nocard",
-- "low" or "dead" (a revoked or held card that would have read, reported unless `bQuiet`). What the reader
-- then does is audited by the caller.
function network.ReaderCheck(client, required, node, bQuiet)
	local carried = network.CardsCarried(client:GetCharacter())

	if (#carried == 0) then
		return false, nil, "nocard"
	end

	for _, held in ipairs(carried) do
		if (held.card and held.record and held.card.state == "active" and held.record.clearance >= required) then
			return true, held
		end
	end

	for _, held in ipairs(carried) do
		if (held.card and held.record and held.card.state != "active" and held.record.clearance >= required) then
			if (!bQuiet) then
				network.Audit({record = held.record, card = held.card.serial, node = node}, "dead card", held.record,
					string.upper(held.card.state) .. " CARD " .. held.card.serial .. " (" .. network.Describe(held.record)
					.. ") PRESENTED", true)
			end

			return false, held, "dead"
		end
	end

	return false, nil, "low"
end

--- The highest clearance on a live card someone carries, for what asks too often to go through their
-- pockets every time (a forcefield asks on every tick someone leans on it): read again every half second,
-- and told to its carrier (local var `netCarried`) so their client predicts the same.
function network.CarriedClearance(client)
	local cached = client.ixNetworkCarried

	if (cached and cached.expires > CurTime()) then
		return cached.clearance
	end

	local best = network.NONE

	for _, held in ipairs(network.CardsCarried(client:GetCharacter())) do
		if (held.card and held.record and held.card.state == "active") then
			best = math.max(best, held.record.clearance)
		end
	end

	client.ixNetworkCarried = {clearance = best, expires = CurTime() + 0.5}

	if (client:GetLocalVar("netCarried", 0) != best) then
		client:SetLocalVar("netCarried", best)
	end

	return best
end
