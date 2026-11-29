-- datanet layer 3: SHA-256 and HMAC against published vectors, scopes, certificates and every way a card fails.
Load("ixhl2rp/plugins/datanet/libs/sh_datanet.lua")
Load("ixhl2rp/plugins/datanet/libs/sh_crypto.lua")
Load("ixhl2rp/plugins/datanet/libs/sh_certs.lua")

local datanet = ix.datanet

Test("SHA-256 matches the published vectors", function()
	Expect("empty", datanet.SHA256Lua(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
	Expect("abc", datanet.SHA256Lua("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
	Expect("two blocks", datanet.SHA256Lua("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"),
		"248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
	Expect("a million a", datanet.SHA256Lua(string.rep("a", 1000000)),
		"cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0")
	-- a length right at a padding edge (55, 56 and 64 bytes)
	Expect("55", #datanet.SHA256Lua(string.rep("x", 55)), 64)
	Expect("56", datanet.SHA256Lua(string.rep("a", 56)),
		"b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a")
	Expect("64", datanet.SHA256Lua(string.rep("a", 64)),
		"ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb")
end)

Test("HMAC-SHA256 matches RFC 4231", function()
	Expect("case 1", datanet.HMAC(string.rep("\11", 20), "Hi There"),
		"b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7")
	Expect("case 2", datanet.HMAC("Jefe", "what do ya want for nothing?"),
		"5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")
	Expect("case 6 (long key)", datanet.HMAC(string.rep("\170", 131),
		"Test Using Larger Than Block-Size Key - Hash Key First"),
		"60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54")
end)

Test("scopes cover exactly, by star, and by prefix", function()
	ExpectTrue("same", datanet.ScopeCovers("door.civic", "door.civic"))
	ExpectTrue("star", datanet.ScopeCovers("*", "keys.export"))
	ExpectTrue("prefix", datanet.ScopeCovers("door.*", "door.civic"))
	ExpectTrue("deeper prefix", datanet.ScopeCovers("door.*", "door.civic.back"))
	ExpectTrue("not a sibling", not datanet.ScopeCovers("door.*", "doors.civic"))
	ExpectTrue("not wider", not datanet.ScopeCovers("door.civic", "door.*"))
	ExpectTrue("prefix within prefix", datanet.ScopesWithin({"door.*"}, {"door.*"}))
	ExpectTrue("narrower within", datanet.ScopesWithin({"door.civic", "field.units"}, {"door.*", "field.*"}))
	local ok, which = datanet.ScopesWithin({"door.civic", "records.read"}, {"door.*"})
	ExpectTrue("outside", not ok)
	Expect("which", which, "records.read")
end)

Test("canonical claims ignore order and the signature", function()
	local a = datanet.Canonical({b = 1, a = "x", sig = "zz", nested = {y = true, x = 2}})
	local b = datanet.Canonical({nested = {x = 2, y = true}, a = "x", b = 1})

	Expect("same", a, b)
	ExpectTrue("types differ", datanet.Canonical({a = 1}) ~= datanet.Canonical({a = "1"}))
end)

-- an authority: a root, an issuing key under it, and the secrets
local function Authority(name)
	local root = {id = "K-" .. name .. "R", name = name, secret = datanet.NewSecret(), created = 1}
	local issuing = {id = "K-" .. name .. "I", name = name .. " REGISTRY", secret = datanet.NewSecret(), created = 2,
		scopes = {"login", "door.*", "records.own"}, realm = root.id}

	root.realm = root.id

	local chain = {datanet.KeyCertificate(issuing, root), datanet.RootCertificate(root)}
	local secrets = {[root.id] = root.secret, [issuing.id] = issuing.secret}

	return {root = root, issuing = issuing, chain = chain, secrets = secrets}
end

local function Card(authority, scopes, serial)
	return {
		cert = datanet.CardCertificate(authority.issuing, {serial = serial or "C-0001", sub = {char = 7, name = "Ada"},
			scopes = scopes or {"login", "door.civic"}, tier = 1, issued = 10, expires = 0}),
		chain = table.Copy(authority.chain),
	}
end

local function Options(authority, extra)
	local options = {
		secretOf = function(kid) return authority.secrets[kid] end,
		trusted = {[authority.root.id] = true},
		revoked = function() return false end,
		now = 100,
	}

	for k, v in pairs(extra or {}) do
		options[k] = v
	end

	return options
end

Test("a good card checks out and grants what it says", function()
	local civil = Authority("CIV")
	local ok, why, info = datanet.CheckCard(Card(civil), Options(civil, {required = "door.civic"}))

	ExpectTrue("ok: " .. tostring(why), ok)
	Expect("root", info.root, civil.root.id)
	Expect("revocations were known", info.revocationUnknown, false)

	local low, reason = datanet.CheckCard(Card(civil), Options(civil, {required = "records.read"}))

	ExpectTrue("doesn't grant records", not low)
	Expect("low", reason, "low")
end)

Test("a card from an untrusted realm, or with nothing on it, fails", function()
	local civil, cell = Authority("CIV"), Authority("CEL")
	local _, reason = datanet.CheckCard(Card(cell), Options(civil))

	Expect("untrusted", reason, "untrusted")

	local _, none = datanet.CheckCard({}, Options(civil))

	Expect("blank", none, "nocert")
end)

Test("a changed claim or a forged signature fails", function()
	local civil = Authority("CIV")
	local card = Card(civil)

	card.cert.scopes = {"*"}

	local _, reason = datanet.CheckCard(card, Options(civil))

	Expect("edited scopes", reason, "forged")

	local forged = Card(civil)

	forged.cert.sig = datanet.Sign("not the secret", forged.cert)

	local _, reason2 = datanet.CheckCard(forged, Options(civil))

	Expect("wrong key", reason2, "forged")
end)

Test("a card signed by a stolen key passes the signature checks: only the record of issue catches it", function()
	local civil = Authority("CIV")
	-- whoever holds the issuing key's secret can make a card just like a real one
	local stolen = Card(civil, {"login", "door.civic"}, "C-FAKE")
	local ok = datanet.CheckCard(stolen, Options(civil))

	ExpectTrue("passes", ok)

	local onRecord = {["C-0001"] = true}
	local caught, reason = datanet.CheckCard(stolen, Options(civil, {recorded = function(serial)
		return onRecord[serial] == true
	end}))

	ExpectTrue("caught", not caught)
	Expect("unrecorded", reason, "unrecorded")
end)

Test("an issuing key can't grant beyond its own scopes, even with a good signature", function()
	local civil = Authority("CIV")
	local card = Card(civil, {"login", "keys.export"})
	local _, reason = datanet.CheckCard(card, Options(civil))

	Expect("scope", reason, "scope")
end)

Test("a revoked card, or a card under a revoked key, fails; with nothing to ask, it passes flagged", function()
	local civil = Authority("CIV")
	local revoked = {["C-0001"] = true}
	local _, reason = datanet.CheckCard(Card(civil), Options(civil, {revoked = function(id) return revoked[id] == true end}))

	Expect("card revoked", reason, "revoked")

	local keyRevoked = {[civil.issuing.id] = true}
	local _, reason2 = datanet.CheckCard(Card(civil, nil, "C-0002"), Options(civil, {revoked = function(id)
		return keyRevoked[id] == true
	end}))

	Expect("key revoked", reason2, "revoked")

	local ok, _, info = datanet.CheckCard(Card(civil), Options(civil, {revoked = function() return nil end}))

	ExpectTrue("passes", ok)
	ExpectTrue("but unknown", info.revocationUnknown)
end)

Test("an expired card fails; a broken chain fails; a destroyed key fails", function()
	local civil = Authority("CIV")
	local card = {
		cert = datanet.CardCertificate(civil.issuing, {serial = "C-9", sub = {}, scopes = {"login"}, issued = 1,
			expires = 50}),
		chain = table.Copy(civil.chain),
	}
	local _, reason = datanet.CheckCard(card, Options(civil))

	Expect("expired", reason, "expired")

	local broken = Card(civil)

	broken.chain = {broken.chain[2]}

	local _, reason2 = datanet.CheckCard(broken, Options(civil))

	Expect("broken", reason2, "broken")

	local _, reason3 = datanet.CheckCard(Card(civil), Options(civil, {secretOf = function(kid)
		return kid ~= civil.issuing.id and civil.secrets[kid] or nil
	end}))

	Expect("unknown", reason3, "unknown")
end)

Test("PINs hash with the serial", function()
	ExpectTrue("differs by card", datanet.PinHash("C-1", "1234") ~= datanet.PinHash("C-2", "1234"))
	Expect("stable", datanet.PinHash("C-1", "1234"), datanet.PinHash("C-1", "1234"))
end)
