local Check = require("./check")
local instrument = require("../src/instrument")

local test, eq = Check.test, Check.eq

test("each statement that begins a line gets a counter", function()
	local code, lines = instrument("local a = 1\nif a then\n\tf(a)\nend", "__hits")
	eq(code, "__hits[1]+=1;local a = 1\n__hits[2]+=1;if a then\n\t__hits[3]+=1;f(a)\nend")
	eq(lines, { 1, 2, 3 })
end)

test("the lines inside brackets, strings and comments get none", function()
	local _, lines = instrument("local a = {\n\tb,\n}\n-- c()\nlocal d = [[\ne()\n]]", "__hits")
	eq(lines, { 1, 5 })
end)

return nil
