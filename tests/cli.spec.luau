local process = require("@lune/process")

local Check = require("./check")

local test, eq, ok = Check.test, Check.eq, Check.ok

local function mutate(...: string)
	return process.exec("lune", { "run", "../src/cli.luau", ... }, { cwd = "example" })
end

test("the example's weak test lets mutants through, its good one and a hung loop none", function()
	local result = mutate("src")
	eq(result.stderr, "")
	eq(result.code, 0)
	ok(string.find(result.stdout, "survived     src/Price.luau:3", 1, true), result.stdout)
	ok(string.find(result.stdout, "not covered  src/Price.luau:9", 1, true), result.stdout)
	ok(not string.find(result.stdout, "src/Count.luau:", 1, true), result.stdout)
	ok(string.match(result.stdout, "100%.0%% +%d+ +[1-9]%d* +0 +0  src/Count%.luau"), result.stdout)
end)

test("only the asked lines are mutated", function()
	local result = mutate("src/Price.luau:9")
	ok(not string.find(result.stdout, "src/Price.luau:3", 1, true), result.stdout)
	ok(string.find(result.stdout, "src/Price.luau:9", 1, true), result.stdout)
end)

test("a sample takes so many of each module", function()
	local result = mutate("--sample", "2", "src")
	ok(string.find(result.stdout, "plan: 4 mutants", 1, true), result.stdout)
end)

test("what is no module of the sources is refused", function()
	eq(mutate("tests/run.luau").code, 2)
	eq(mutate("src/Missing.luau").code, 2)
	eq(mutate().code, 2)
end)

return nil
