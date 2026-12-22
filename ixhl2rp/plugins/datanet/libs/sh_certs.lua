-- Certificates: what a card says about its holder, signed by a key, and the chain of key certificates up to a root.
-- Pure functions: the caller says which secrets exist, which roots a device trusts and what it knows of
-- revocations, so the same checks run on a door with a fresh hub and on one that has heard nothing for a week.
ix.datanet = ix.datanet or {}

local datanet = ix.datanet

-- ------------------------------------------------------------------ canonical claims

local function Encode(value, out)
	local kind = type(value)

	if (kind == "table") then
		local keys = {}

		for key in pairs(value) do
			if (key != "sig") then
				keys[#keys + 1] = key
			end
		end

		table.sort(keys, function(a, b)
			return tostring(a) < tostring(b)
		end)

		out[#out + 1] = "{"

		for _, key in ipairs(keys) do
			out[#out + 1] = tostring(key) .. "="
			Encode(value[key], out)
			out[#out + 1] = ";"
		end

		out[#out + 1] = "}"
	elseif (kind == "string") then
		out[#out + 1] = string.format("%q", value)
	elseif (kind == "number") then
		out[#out + 1] = string.format("%.17g", value)
	else
		out[#out + 1] = tostring(value)
	end
end

--- The one way a set of claims is written down to be signed: keys sorted, values typed, the signature left out.
function datanet.Canonical(claims)
	local out = {}

	Encode(claims, out)

	return table.concat(out)
end

--- Signs claims with a secret. Returns the signature (it is not put into the claims).
function datanet.Sign(secret, claims)
	return datanet.HMAC(secret, datanet.Canonical(claims))
end

-- ------------------------------------------------------------------ scopes

--- Whether a granted scope covers a required one: the same, "*", or a prefix ending ".*" ("door.*" covers
--- "door.civic" and "door.civic.back").
function datanet.ScopeCovers(granted, required)
	if (granted == "*" or granted == required) then
		return true
	end

	if (granted:sub(-2) == ".*") then
		local prefix = granted:sub(1, -2)

		return required:sub(1, #prefix) == prefix
	end

	return false
end

--- Whether any of a list of granted scopes covers the required one.
function datanet.HasScope(scopes, required)
	for _, scope in ipairs(scopes or {}) do
		if (datanet.ScopeCovers(scope, required)) then
			return true
		end
	end

	return false
end

--- Whether every scope in `scopes` is one `allowed` may grant: an issuing key limited to `door.*` can grant
--- `door.civic` or `door.*`, never `records.read`.
function datanet.ScopesWithin(scopes, allowed)
	for _, scope in ipairs(scopes or {}) do
		if (!datanet.HasScope(allowed, scope)) then
			return false, scope
		end
	end

	return true
end

-- ------------------------------------------------------------------ issuing

--- A root key's own certificate: it signs itself.
function datanet.RootCertificate(key)
	local cert = {kid = key.id, name = key.name, realm = key.id, scopes = {"*"}, issued = key.created or 0}

	cert.sig = datanet.Sign(key.secret, cert)

	return cert
end

--- An issuing key's certificate, signed by its parent key.
function datanet.KeyCertificate(key, parent)
	local cert = {kid = key.id, name = key.name, parent = parent.id, realm = parent.realm or parent.id,
		scopes = key.scopes or {}, issued = key.created or 0}

	cert.sig = datanet.Sign(parent.secret, cert)

	return cert
end

--- A card's certificate, signed by the key that issues it. `claims` = {serial, sub = {char, name, number},
--- scopes, tier, tierName, issued, expires (0: never)}.
function datanet.CardCertificate(key, claims)
	local cert = table.Copy(claims)

	cert.iss = key.id
	cert.realm = key.realm or key.id
	cert.sig = datanet.Sign(key.secret, cert)

	return cert
end

-- ------------------------------------------------------------------ checking

datanet.CARD_REASONS = {
	nocert = "NO CERTIFICATE ON IT",
	broken = "ITS CHAIN IS BROKEN",
	untrusted = "NOT AN AUTHORITY THIS NODE TRUSTS",
	unknown = "SIGNED BY A KEY NOTHING KNOWS",
	forged = "A SIGNATURE DOES NOT HOLD",
	scope = "IT GRANTS MORE THAN ITS ISSUER MAY",
	expired = "EXPIRED",
	revoked = "REVOKED",
	unrecorded = "NO RECORD OF ITS ISSUE",
	low = "IT DOES NOT GRANT THAT",
}

--- Checks a card's data at a device. `options`:
---   secretOf(kid) -> the key's secret, or nil when no such key exists
---   trusted       -> {[root kid] = true}: the roots this device trusts
---   revoked(id)   -> true when a card serial or key id is revoked, false when it's known not to be, nil when
---                    the device has nothing to ask (no source): the check then passes with `unknown` set
---   recorded(serial) -> true/false whether its issue is on record, or nil to skip that check
---   now           -> the time, for expiry
---   required      -> a scope the card must grant, or nil
--- Returns ok, reason (a key of CARD_REASONS), and info {cert, root, revocationUnknown}.
function datanet.CheckCard(card, options)
	local cert = istable(card) and card.cert
	local info = {cert = cert}

	if (!istable(cert) or !isstring(cert.iss) or !isstring(cert.sig)) then
		return false, "nocert", info
	end

	local chain = istable(card.chain) and card.chain or {}

	-- the chain runs from the card's issuer up to a root that signed itself
	if (#chain == 0 or !istable(chain[1]) or chain[1].kid != cert.iss) then
		return false, "broken", info
	end

	for i = 1, #chain do
		local link = chain[i]

		if (!istable(link) or !isstring(link.kid) or !isstring(link.sig)) then
			return false, "broken", info
		end

		if (i < #chain and link.parent != chain[i + 1].kid) then
			return false, "broken", info
		end
	end

	local root = chain[#chain]

	info.root = root.kid

	if (root.parent != nil) then
		return false, "broken", info
	end

	if (!(options.trusted or {})[root.kid]) then
		return false, "untrusted", info
	end

	-- every signature, with the secret of the key that made it
	local secret = options.secretOf(cert.iss)

	if (!secret) then
		return false, "unknown", info
	end

	if (datanet.Sign(secret, cert) != cert.sig) then
		return false, "forged", info
	end

	for _, link in ipairs(chain) do
		local signer = options.secretOf(link.parent or link.kid)

		if (!signer) then
			return false, "unknown", info
		end

		if (datanet.Sign(signer, link) != link.sig) then
			return false, "forged", info
		end
	end

	-- each grants no more than the one above it may
	if (!datanet.ScopesWithin(cert.scopes, chain[1].scopes)) then
		return false, "scope", info
	end

	for i = 1, #chain - 1 do
		if (!datanet.ScopesWithin(chain[i].scopes, chain[i + 1].scopes)) then
			return false, "scope", info
		end
	end

	if ((tonumber(cert.expires) or 0) > 0 and (options.now or 0) > cert.expires) then
		return false, "expired", info
	end

	-- what needs data: has the card, or any key above it, been revoked since; was its issue recorded
	if (options.revoked) then
		local unknown = false

		for _, id in ipairs({cert.serial, unpack(chain, 1, #chain)}) do
			local subject = istable(id) and id.kid or id
			local answer = subject and options.revoked(subject)

			if (answer == true) then
				return false, "revoked", info
			elseif (answer == nil) then
				unknown = true
			end
		end

		info.revocationUnknown = unknown
	else
		info.revocationUnknown = true
	end

	if (options.recorded) then
		local answer = options.recorded(cert.serial)

		if (answer == false) then
			return false, "unrecorded", info
		end
	end

	if (options.required and !datanet.HasScope(cert.scopes, options.required)) then
		return false, "low", info
	end

	return true, nil, info
end

-- ------------------------------------------------------------------ PINs

--- What a card keeps of its PIN: a hash with its serial, so the same PIN on two cards keeps two hashes.
function datanet.PinHash(serial, pin)
	return datanet.SHA256(tostring(serial) .. ":" .. tostring(pin))
end
