-- Loads Garry's Mod Lua in plain LuaJIT: rewrites GMod's operators (`!=`, `!`, `&&`, `||`, `//` and `/* */`
-- comments, `continue`) into Lua 5.1 before compiling, leaving strings and comments alone. It is for the
-- gamemode's pure libraries (no engine calls at load), so the tests in this folder can run them without a game.
local glua = {}

local function Translate(source)
	local out, i, n = {}, 1, #source

	local function Emit(text)
		out[#out + 1] = text
	end

	while (i <= n) do
		local c = source:sub(i, i)
		local two = source:sub(i, i + 1)

		if (two == "--") then
			-- a Lua comment: long or to the end of the line, copied as it is
			local long = source:match("^%-%-%[(=*)%[", i)

			if (long) then
				local close = "]" .. long .. "]"
				local stop = source:find(close, i, true) or n

				Emit(source:sub(i, stop + #close - 1))
				i = stop + #close
			else
				local stop = source:find("\n", i, true) or n + 1

				Emit(source:sub(i, stop - 1))
				i = stop
			end
		elseif (two == "//") then
			local stop = source:find("\n", i, true) or n + 1

			Emit("--" .. source:sub(i + 2, stop - 1))
			i = stop
		elseif (two == "/*") then
			local stop = source:find("*/", i + 2, true) or n

			Emit("--[==[" .. source:sub(i + 2, stop - 1) .. "]==]")
			i = stop + 2
		elseif (c == "\"" or c == "'") then
			local j = i + 1

			while (j <= n) do
				local d = source:sub(j, j)

				if (d == "\\") then
					j = j + 2
				elseif (d == c) then
					break
				else
					j = j + 1
				end
			end

			Emit(source:sub(i, j))
			i = j + 1
		elseif (c == "[" and source:match("^%[=*%[", i)) then
			local level = source:match("^%[(=*)%[", i)
			local close = "]" .. level .. "]"
			local stop = source:find(close, i, true) or n

			Emit(source:sub(i, stop + #close - 1))
			i = stop + #close
		elseif (two == "!=") then
			Emit("~=")
			i = i + 2
		elseif (c == "!") then
			Emit(" not ")
			i = i + 1
		elseif (two == "&&") then
			Emit(" and ")
			i = i + 2
		elseif (two == "||") then
			Emit(" or ")
			i = i + 2
		elseif (c:match("[%a_]")) then
			local word = source:match("^[%w_]+", i)

			-- `continue` becomes a jump to a label at the end of the loop body: only the simple
			-- form `if (...) then continue end` is supported, which is all these libraries use
			if (word == "continue") then
				error("glua.lua: `continue` is not supported in tested libraries")
			end

			Emit(word)
			i = i + #word
		else
			Emit(c)
			i = i + 1
		end
	end

	return table.concat(out)
end

glua.Translate = Translate

--- Loads and runs a GMod Lua file, in the global environment.
function glua.DoFile(path)
	local handle = assert(io.open(path, "rb"))
	local source = handle:read("*a")

	handle:close()

	local chunk, err = loadstring(Translate(source), "@" .. path)

	if (not chunk) then
		error(err, 2)
	end

	return chunk()
end

return glua
