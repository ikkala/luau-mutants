local fs = require("@lune/fs")
local process = require("@lune/process")
local serde = require("@lune/serde")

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

test("a module's slow specs left out are told, and --all-tests takes them in", function()
	local folder = string.match(process.exec("mktemp", { "-d" }).stdout, "%S+") :: string
	local modulesBySpec = { ["tests/Quick.spec.luau"] = { "src/A.luau" }, ["tests/Slow.spec.luau"] = { "src/A.luau", "src/B.luau" } }
	local hits = { ["src/A.luau"] = { ["1"] = 1 }, ["src/B.luau"] = { ["1"] = 1 } }
	fs.writeDir(folder .. "/src")
	fs.writeFile(folder .. "/src/A.luau", "return 1 + 2\n")
	fs.writeFile(folder .. "/src/B.luau", "return 1 + 2\n")
	fs.writeFile(folder .. "/list.json", serde.encode("json", { modulesBySpec = modulesBySpec }))
	fs.writeFile(folder .. "/Quick.json", serde.encode("json", { failed = {}, hits = { ["src/A.luau"] = hits["src/A.luau"] } }))
	fs.writeFile(folder .. "/Slow.json", serde.encode("json", { failed = {}, hits = hits }))
	fs.writeFile(folder .. "/mutant.json", '{"failed": []}')
	local run = 'name=$(basename "$1" .spec.luau); [ "$name" = Slow ] && sleep 7; cp "$name.json" "$0"'
	fs.writeFile(folder .. "/luau-mutants.json", serde.encode("json", {
		sources = { "src" },
		list = { "cp", "list.json", "{out}" },
		run = { "sh", "-c", run, "{out}", "{spec}" },
		mutant = { "cp", "mutant.json", "{out}" },
	}))
	local cli = string.match(process.exec("realpath", { "src/cli.luau" }).stdout, "%S+") :: string
	local function runIt(...: string): string
		return process.exec("lune", { "run", cli, ..., "src" }, { cwd = folder, env = { PATH = process.env.PATH, HOME = process.env.HOME, MUTANTS_JOBS = "1" } }).stdout
	end
	local quick, all = runIt(), runIt("--all-tests")
	fs.removeDir(folder)
	ok(string.find(quick, "src/A.luau: 1 slow specs that load it were left out", 1, true), quick)
	ok(string.find(quick, "only slow specs, all left out, load src/B.luau", 1, true), quick)
	ok(not string.find(all, "slow specs", 1, true), all)
	ok(string.find(all, "src/B.luau:1", 1, true), all)
end)

test("what is no module of the sources is refused", function()
	eq(mutate("tests/run.luau").code, 2)
	eq(mutate("src/Missing.luau").code, 2)
	eq(mutate().code, 2)
end)

return nil
