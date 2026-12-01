-- Hashing for the datanet's keys: SHA-256 and HMAC-SHA256. The game's own util.SHA256 is used where there is one;
-- the same function in Lua stands in elsewhere (and checks it). Only the server signs or checks anything: a key's
-- secret never leaves it.
ix.datanet = ix.datanet or {}

local datanet = ix.datanet
local bit = bit or require("bit")
local band, bor, bxor, bnot = bit.band, bit.bor, bit.bxor, bit.bnot
local rshift, lshift, ror = bit.rshift, bit.lshift, bit.ror
local tobit = bit.tobit

local K = {
	0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
	0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
	0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
	0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
	0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
	0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
	0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
	0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
}

--- SHA-256 of a string, in Lua, as 64 lower-case hex digits.
function datanet.SHA256Lua(message)
	local h0, h1, h2, h3 = 0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a
	local h4, h5, h6, h7 = 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
	local length = #message

	-- padding: a 1 bit, zeros, and the length in bits as 64 bits
	local bits = length * 8

	message = message .. "\128" .. string.rep("\0", (55 - length) % 64)
		.. string.char(0, 0, 0, 0, band(rshift(bits, 24), 255), band(rshift(bits, 16), 255),
			band(rshift(bits, 8), 255), band(bits, 255))

	local w = {}

	for chunk = 1, #message, 64 do
		for i = 0, 15 do
			local a, b, c, d = message:byte(chunk + i * 4, chunk + i * 4 + 3)

			w[i] = bor(lshift(a, 24), lshift(b, 16), lshift(c, 8), d)
		end

		for i = 16, 63 do
			local s0 = bxor(ror(w[i - 15], 7), ror(w[i - 15], 18), rshift(w[i - 15], 3))
			local s1 = bxor(ror(w[i - 2], 17), ror(w[i - 2], 19), rshift(w[i - 2], 10))

			w[i] = tobit(w[i - 16] + s0 + w[i - 7] + s1)
		end

		local a, b, c, d, e, f, g, h = h0, h1, h2, h3, h4, h5, h6, h7

		for i = 0, 63 do
			local s1 = bxor(ror(e, 6), ror(e, 11), ror(e, 25))
			local ch = bxor(band(e, f), band(bnot(e), g))
			local temp1 = tobit(h + s1 + ch + K[i + 1] + w[i])
			local s0 = bxor(ror(a, 2), ror(a, 13), ror(a, 22))
			local maj = bxor(band(a, b), band(a, c), band(b, c))
			local temp2 = tobit(s0 + maj)

			h, g, f, e, d, c, b, a = g, f, e, tobit(d + temp1), c, b, a, tobit(temp1 + temp2)
		end

		h0, h1, h2, h3 = tobit(h0 + a), tobit(h1 + b), tobit(h2 + c), tobit(h3 + d)
		h4, h5, h6, h7 = tobit(h4 + e), tobit(h5 + f), tobit(h6 + g), tobit(h7 + h)
	end

	return string.format("%08x%08x%08x%08x%08x%08x%08x%08x",
		h0 % 2 ^ 32, h1 % 2 ^ 32, h2 % 2 ^ 32, h3 % 2 ^ 32, h4 % 2 ^ 32, h5 % 2 ^ 32, h6 % 2 ^ 32, h7 % 2 ^ 32)
end

-- The game's own SHA-256 is used only if it hashes every byte of a string, NUL bytes included (an HMAC hashes binary):
-- checked once against the Lua one.
local engineHash

local function EngineHashes()
	if (engineHash == nil) then
		local probe = "datanet\0probe\255\0"

		engineHash = util != nil and util.SHA256 != nil
			and string.lower(util.SHA256(probe)) == datanet.SHA256Lua(probe) or false
	end

	return engineHash
end

--- SHA-256 of a string as 64 lower-case hex digits: the game's own where it hashes every byte, else the Lua one.
function datanet.SHA256(message)
	if (EngineHashes()) then
		return string.lower(util.SHA256(message))
	end

	return datanet.SHA256Lua(message)
end

local function FromHex(hex)
	return (hex:gsub("..", function(pair)
		return string.char(tonumber(pair, 16))
	end))
end

local function XorWith(text, byte)
	return (text:gsub(".", function(c)
		return string.char(bxor(c:byte(), byte))
	end))
end

--- HMAC-SHA256 of a message under a key, as 64 hex digits.
function datanet.HMAC(key, message)
	if (#key > 64) then
		key = FromHex(datanet.SHA256(key))
	end

	key = key .. string.rep("\0", 64 - #key)

	local inner = FromHex(datanet.SHA256(XorWith(key, 0x36) .. message))

	return datanet.SHA256(XorWith(key, 0x5c) .. inner)
end

--- A new secret: 32 hex digits. Made only on the server, kept only there.
function datanet.NewSecret()
	local parts = {}

	for i = 1, 8 do
		parts[i] = string.format("%04x", math.random(0, 65535))
	end

	return table.concat(parts)
end
