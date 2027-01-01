local Mutants = require("./mutants")

export type Range = { from: number, to: number }
export type Targets = { [string]: { Range } | "whole" }
export type Hits = { [string]: { [string]: number } }
export type SpecRun = { path: string, seconds: number, hits: Hits }
export type Outcome = "killed" | "timed out" | "survived" | "not covered"
export type Job = { module: string, mutant: Mutants.Mutant, source: string, specs: { SpecRun }, outcome: Outcome }

local SPECS_A_MUTANT_S = 12
local SHOWN_TEXT_LENGTH = 70
local SHOWN_SPECS = 5

local Plan = {}

local function addRange(targets: Targets, path: string, range: Range)
	local ranges = targets[path] or {}
	if ranges ~= "whole" then
		table.insert(ranges, range)
		targets[path] = ranges
	end
end

function Plan.targets(places: { string }, modulesUnder: (string) -> { string }): Targets
	local targets: Targets = {}
	for _, place in places do
		local path, from, to = string.match(place, "^(.-):(%d+)%-?(%d*)$")
		if path and from then
			local first = tonumber(from) :: number
			addRange(targets, path, { from = first, to = tonumber(to) or first })
		else
			for _, module in modulesUnder((string.gsub(place, "/$", ""))) do
				targets[module] = "whole"
			end
		end
	end
	return targets
end

function Plan.changedPlaces(diff: string): { string }
	local places = {}
	local file: string? = nil
	for line in string.gmatch(diff, "[^\n]+") do
		if string.sub(line, 1, 4) == "+++ " then
			file = string.match(line, "^%+%+%+ b/([^\t]+)")
		elseif file then
			local from, count = string.match(line, "^@@ %-%S+ %+(%d+),?(%d*) @@")
			local first, lineCount = tonumber(from), tonumber(count) or 1
			if first and lineCount > 0 then
				table.insert(places, `{file}:{first}-{first + lineCount - 1}`)
			end
		end
	end
	return places
end

function Plan.sample<T>(items: { T }, count: number): { T }
	if #items <= count then
		return items
	end
	local taken = {}
	for k = 1, count do
		table.insert(taken, items[math.floor((k - 0.5) * #items / count) + 1])
	end
	return taken
end

function Plan.nameOf(path: string): string
	return string.match(path, "([^/%.]+)[^/]*$") or path
end

function Plan.covering(runs: { SpecRun }, module: string, statementLine: number, allTests: boolean): { SpecRun }
	local found = {}
	for _, run in runs do
		local hits = run.hits[module]
		if hits and (statementLine == Mutants.NO_STATEMENT or (hits[tostring(statementLine)] or 0) > 0) then
			table.insert(found, run)
		end
	end
	local ownName = Plan.nameOf(module)
	table.sort(found, function(a, b)
		local aOwn, bOwn = Plan.nameOf(a.path) == ownName, Plan.nameOf(b.path) == ownName
		if aOwn ~= bOwn then
			return aOwn
		end
		return a.seconds < b.seconds
	end)
	if allTests then
		return found
	end
	local within, seconds = {}, 0
	for k, run in found do
		seconds += run.seconds
		if k == 1 or seconds <= SPECS_A_MUTANT_S then
			table.insert(within, run)
		end
	end
	return within
end

local function shown(text: string): string
	local line = string.match(text, "^[^\n]*") or ""
	return if line ~= text or #line > SHOWN_TEXT_LENGTH then string.sub(line, 1, SHOWN_TEXT_LENGTH) .. " …" else line
end

local function foldersShared(path: string, other: string): number
	local folders = {}
	for folder in string.gmatch(path, "([^/]+)/") do
		folders[folder] = true
	end
	local count = 0
	for folder in string.gmatch(other, "([^/]+)/") do
		count += if folders[folder] then 1 else 0
	end
	return count
end

function Plan.nearestFirst(specs: { string }, module: string): { string }
	local sorted = table.clone(specs)
	table.sort(sorted, function(a, b)
		local aShared, bShared = foldersShared(module, a), foldersShared(module, b)
		return if aShared == bShared then a < b else aShared > bShared
	end)
	return sorted
end

function Plan.slowSpecsByModule(slowSpecs: { string }, modulesBySpec: { [string]: { string } }): { [string]: { string } }
	local byModule: { [string]: { string } } = {}
	for _, spec in slowSpecs do
		for _, module in modulesBySpec[spec] do
			local specs = byModule[module] or {}
			table.insert(specs, spec)
			byModule[module] = specs
		end
	end
	return byModule
end

local function leftOutWarning(module: string, slowSpecs: { string }): string
	local nearest = Plan.nearestFirst(slowSpecs, module)
	local names = table.concat(nearest, ", ", 1, math.min(#nearest, SHOWN_SPECS))
	local more = if #nearest > SHOWN_SPECS then ", …" else ""
	return `{module}: {#nearest} slow specs that load it were left out and may catch what survived or is not covered (--all-tests takes them in): {names}{more}`
end

function Plan.report(jobs: { Job }, slowSpecsByModule: { [string]: { string } }): string
	local out = {}
	local counts: { [string]: { [Outcome]: number } } = {}
	local modules = {}
	local lastLine = ""
	for _, job in jobs do
		if not counts[job.module] then
			counts[job.module] = { killed = 0, ["timed out"] = 0, survived = 0, ["not covered"] = 0 }
			table.insert(modules, job.module)
		end
		counts[job.module][job.outcome] += 1
		local mutant = job.mutant
		local place = `{job.module}:{mutant.line}`
		if job.outcome == "survived" then
			local change = if mutant.replacement == "" then "taken out" else `→ {shown(mutant.replacement)}`
			table.insert(out, `survived     {place}  {shown(mutant.original)}  {change}`)
		elseif job.outcome == "not covered" and lastLine ~= place then
			lastLine = place
			table.insert(out, `not covered  {place}`)
		end
	end
	table.insert(out, "\n  score  killed  timed out  survived  not covered")
	local warnings = {}
	for _, module in modules do
		local c = counts[module]
		local caught = c.killed + c["timed out"]
		local all = caught + c.survived + c["not covered"]
		table.insert(
			out,
			string.format("%6.1f%% %7d %10d %9d %12d  %s", caught / all * 100, c.killed, c["timed out"], c.survived, c["not covered"], module)
		)
		if caught < all and slowSpecsByModule[module] then
			table.insert(warnings, "\n" .. leftOutWarning(module, slowSpecsByModule[module]))
		end
	end
	table.move(warnings, 1, #warnings, #out + 1, out)
	return table.concat(out, "\n")
end

return Plan
