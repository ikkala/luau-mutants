local Check = require("./check")
local Mutants = require("../src/mutants")

local test, eq, ok = Check.test, Check.eq, Check.ok

local function mutations(source, lines)
	local found = {}
	for _, mutant in Mutants.of(source, lines) do
		found[#found + 1] = Mutants.apply(source, mutant)
	end
	return found
end

test("a comparison becomes its opposite or moves its bound", function()
	eq(mutations("local a = b == c"), { "local a = b ~= c" })
	eq(mutations("local a = b < c"), { "local a = b <= c", "local a = b >= c" })
end)

test("a minus between values becomes a plus, one before a value is left out", function()
	eq(mutations("local a = b - c"), { "local a = b + c" })
	eq(mutations("local a = f(x) - 1"), { "local a = f(x) + 1", "local a = f(x) - 2" })
	eq(mutations("local a = -c"), { "local a = c" })
	eq(mutations("local a = f(-c)"), { "local a = f(c)" })
end)

test("what is in strings and comments is left as it is", function()
	eq(mutations('local a = "b == c" -- d < e'), {})
end)

test("a condition is always true or always false, a loop's only false", function()
	eq(mutations("if a then\nend"), { "if true then\nend", "if false then\nend" })
	eq(mutations("while f(a) do\nend"), { "while false do\nend" })
	eq(mutations("local a = if b then 1 else 2"), { "local a = if true then 1 else 2", "local a = if false then 1 else 2" })
end)

test("the condition ends at its own then, not at that of an if within it", function()
	eq(mutations("if (if a then b else c) then\nend")[1], "if true then\nend")
	eq(mutations("if if a then b else c then\nend")[1], "if true then\nend")
end)

test("a call is taken out whole, over its lines and what it is given", function()
	eq(mutations("foo(function()\n\tlocal a = 1\nend, 2)\nlocal b = 1"), { "\nlocal b = 1" })
	eq(mutations("do\n\ta = if b\n\t\tthen 1\n\t\telse 2\nend")[1], "do\n\t\nend")
	eq(mutations("for _, a in b do\n\tcontinue\nend"), { "for _, a in b do\n\t\nend" })
end)

test("a type, a local and what is only written to the log stay", function()
	eq(mutations('type A = B\nlocal a = 1\nwarn("x")'), {})
end)

test("only what is on the asked lines is mutated", function()
	eq(mutations("local a = b + c\nlocal d = e + f", { { from = 2, to = 2 } }), { "local a = b + c\nlocal d = e - f" })
end)

local function has(source, mutated)
	local found = mutations(source)
	ok(table.find(found, mutated), "no " .. mutated .. " among " .. table.concat(found, " | "))
end

test("what a function returns becomes nil, but not what the module does", function()
	eq(mutations("local function f()\n\treturn a, b\nend\nreturn f"), { "local function f()\n\treturn nil\nend\nreturn f" })
	eq(mutations("local f = function() return {\n\ta,\n} end"), { "local f = function() return nil end" })
	has("local function f()\n\treturn if a then b else c\nend", "local function f()\n\treturn nil\nend")
	eq(mutations("local function f()\n\tif a then\n\t\treturn\n\tend\n\treturn nil\nend"), {
		"local function f()\n\tif true then\n\t\treturn\n\tend\n\treturn nil\nend",
		"local function f()\n\tif false then\n\t\treturn\n\tend\n\treturn nil\nend",
	})
end)

test("a whole number that counts is one off, a measure is not", function()
	has("local a = b[1]", "local a = b[2]")
	has("local a = #b - 1", "local a = #b - 2")
	has("local a = #b > 0", "local a = #b > 1")
	eq(mutations("local a = f(-1)"), { "local a = f(1)" })
	eq(mutations("local a, b = 12, 0.5"), {})
	eq(mutations("local a = b + 12"), { "local a = b - 12" })
end)

test("a loop from a number to another ends one short, over its step too", function()
	eq(mutations("for i = 1, #a do\nend"), { "for i = 1, (#a) - 1 do\nend" })
	has("for i = f(1, 2), n, -1 do\nend", "for i = f(1, 2), (n) - 1, -1 do\nend")
	eq(mutations("for a, b in c do\nend"), {})
end)

test("a guard against nil and a default are taken out", function()
	has("local a = b.c and b.c.d", "local a = b.c.d")
	has("local a = b ~= nil and b.c", "local a = b.c")
	has("local a = f(b or 0, c)", "local a = f(b , c)")
	has("local a = b or {}", "local a = b ")
	has('local a = b or "c"', "local a = b ")
	eq(mutations("local a = b and c"), { "local a = b or c" })
	eq(mutations("local a = b or c"), { "local a = b and c" })
	eq(mutations('local a = not b and b.c'), { "local a =  b and b.c", "local a = not b or b.c" })
end)

test("what would be the same is not made, nor one mutant twice", function()
	eq(mutations("local a = b + 0"), { "local a = b + 1" })
	eq(mutations("local a = b * 1"), {})
	has("local a = b + 0 * c", "local a = b - 0 * c")
	local seen = {}
	for _, text in mutations("while a and a.b do\n\tc()\nend") do
		ok(not seen[text], "twice: " .. text)
		seen[text] = true
	end
end)

test("a math function becomes another", function()
	eq(mutations("local a = math.min(b, c)"), { "local a = math.max(b, c)" })
	eq(mutations("local a = math.abs(b)"), { "local a = (b)" })
	eq(mutations("local a = math.huge"), {})
end)

local function statementLineOf(source, original)
	for _, mutant in Mutants.of(source) do
		if mutant.original == original then
			return mutant.statementLine
		end
	end
	return nil
end

test("a mutant goes by the statement it is in, also after a function within it", function()
	eq(statementLineOf("local a = {\n\tb + c,\n}", "+"), 1)
	eq(statementLineOf("local a = f(function()\n\tlocal b = 1\nend, c + d)", "+"), 1)
	eq(statementLineOf("local x = 1\nif a then\n\tlocal b = 1\nelseif c + d then\nend", "+"), 2)
end)

return nil
