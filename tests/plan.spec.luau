local Check = require("./check")
local Plan = require("../src/plan")

local test, eq, ok = Check.test, Check.eq, Check.ok

local function run(path, seconds, line, count)
	return { path = path, seconds = seconds, hits = { ["src/A.luau"] = { [tostring(line)] = count or 1 } } }
end

local function paths(runs)
	local found = {}
	for _, its in runs do
		table.insert(found, its.path)
	end
	return found
end

test("a place is a module's lines, a whole module or a folder's modules", function()
	local function under(path)
		return if path == "src/F" then { "src/F/B.luau", "src/F/C.luau" } else { path }
	end
	eq(Plan.targets({ "src/A.luau:3-5", "src/A.luau:9" }, under), { ["src/A.luau"] = { { from = 3, to = 5 }, { from = 9, to = 9 } } })
	eq(Plan.targets({ "src/A.luau", "src/A.luau:9" }, under)["src/A.luau"], "whole")
	local folder = Plan.targets({ "src/F/" }, under)
	ok(folder["src/F/B.luau"] == "whole" and folder["src/F/C.luau"] == "whole")
end)

test("a diff's changed places are its new lines, not what it only took out or deleted", function()
	local diff = table.concat({
		"--- a/src/A.luau", "+++ b/src/A.luau", "@@ -1,2 +1,3 @@", "@@ -9 +10 @@", "@@ -12,2 +12,0 @@",
		"--- a/src/B.luau", "+++ /dev/null", "@@ -1,4 +0,0 @@",
	}, "\n")
	eq(Plan.changedPlaces(diff), { "src/A.luau:1-3", "src/A.luau:10-10" })
end)

test("the specs that ran the line are tried, the module's own first and then the quickest", function()
	local runs = { run("tests/Slow.spec.luau", 3, 4), run("tests/Quick.spec.luau", 1, 4), run("tests/A.spec.luau", 4, 4), run("tests/Other.spec.luau", 1, 5), run("tests/Not.spec.luau", 1, 4, 0) }
	eq(paths(Plan.covering(runs, "src/A.luau", 4, false)), { "tests/A.spec.luau", "tests/Quick.spec.luau", "tests/Slow.spec.luau" })
	eq(paths(Plan.covering(runs, "src/B.luau", 4, false)), {})
end)

test("specs over a mutant's time are left out unless all are asked for, the first never", function()
	local runs = { run("tests/A.spec.luau", 60, 4), run("tests/B.spec.luau", 1, 4) }
	eq(paths(Plan.covering(runs, "src/A.luau", 4, false)), { "tests/A.spec.luau" })
	eq(#Plan.covering(runs, "src/A.luau", 4, true), 2)
end)

test("a sample is spread over all, and is all where there are no more", function()
	eq(Plan.sample({ 1, 2, 3, 4, 5, 6, 7, 8, 9 }, 3), { 2, 5, 8 })
	eq(Plan.sample({ 1, 2 }, 3), { 1, 2 })
	eq(Plan.sample({ 1, 2 }, math.huge), { 1, 2 })
end)

local function job(outcome, line)
	local mutant = { at = 1, length = 1, line = line, original = "+", replacement = "-", statementLine = line }
	return { module = "src/A.luau", mutant = mutant, source = "", specs = {}, outcome = outcome }
end

test("slow specs are told by the modules they load", function()
	local modulesBySpec = { ["tests/A.spec.luau"] = { "src/A.luau", "src/B.luau" }, ["tests/B.spec.luau"] = { "src/B.luau" }, ["tests/C.spec.luau"] = { "src/C.luau" } }
	eq(Plan.slowSpecsByModule({ "tests/A.spec.luau", "tests/B.spec.luau" }, modulesBySpec), {
		["src/A.luau"] = { "tests/A.spec.luau" },
		["src/B.luau"] = { "tests/A.spec.luau", "tests/B.spec.luau" },
	})
end)

test("the specs in the folders of a module come first", function()
	eq(Plan.nearestFirst({ "tests/A.spec.luau", "tests/Map/Z.spec.luau", "tests/Map/Tile/Z.spec.luau", "tests/Map/Tile/B.spec.luau" }, "src/Map/Tile/M.luau"), {
		"tests/Map/Tile/B.spec.luau", "tests/Map/Tile/Z.spec.luau", "tests/Map/Z.spec.luau", "tests/A.spec.luau",
	})
end)

test("the report warns of the slow specs left out where a mutant was not caught, naming a few", function()
	local few = { ["src/A.luau"] = { "tests/S1.spec.luau", "tests/S2.spec.luau" } }
	local many = { ["src/A.luau"] = { "tests/S1.spec.luau", "tests/S2.spec.luau", "tests/S3.spec.luau", "tests/S4.spec.luau", "tests/S5.spec.luau", "tests/S6.spec.luau" } }
	for _, outcome in { "survived", "not covered" } do
		local report = Plan.report({ job("killed", 1), job(outcome, 2) }, few)
		ok(string.find(report, "src/A.luau: 2 slow specs", 1, true), report)
		ok(string.match(report, "tests/S1%.spec%.luau, tests/S2%.spec%.luau$"), report)
	end
	local cut = Plan.report({ job("survived", 1) }, many)
	ok(string.match(cut, "src/A%.luau: 6 slow specs.*tests/S5%.spec%.luau, …$"), cut)
	for _, report in { Plan.report({ job("killed", 1), job("timed out", 2) }, few), Plan.report({ job("survived", 1) }, {}) } do
		ok(not string.find(report, "slow specs", 1, true), report)
	end
end)

test("the report lists the survivors and counts each module's", function()
	local report = Plan.report({ job("killed", 1), job("survived", 2), job("not covered", 3), job("not covered", 3) }, {})
	ok(string.find(report, "survived     src/A.luau:2  +  → -", 1, true), report)
	eq(select(2, string.gsub(report, "not covered  src/A.luau:3", "")), 1)
	ok(string.find(report, "  25.0%       1          0         1            2  src/A.luau", 1, true), report)
end)

return nil
