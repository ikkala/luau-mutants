local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local serde = require("@lune/serde")
local stdio = require("@lune/stdio")
local task = require("@lune/task")

local Mutants = require("./mutants")
local Plan = require("./plan")

local STARTING_S = 3
local TIMES_SLOWER_IS_HUNG = 4
local TIME_TO_END_S = 2
local SLOW_SPEC_S = 5
local USAGE = [[
usage: lune run cli.luau [--config file] [--all-tests] [--sample n] <Module.luau | folder | Module.luau:from-to>...
       lune run cli.luau [--config file] [--all-tests] [--sample n] --changed-since <git ref>]]

type Config = { sources: { string }, list: { string }, run: { string }, mutant: { string } }
type Found = { failed: { string }?, hits: Plan.Hits?, modulesBySpec: { [string]: { string } }? }

local function stop(message: string): never
	stdio.ewrite(message .. "\n")
	return process.exit(2)
end

local args = table.clone(process.args)
local function takeOption(name: string, hasValue: boolean): string?
	local at = table.find(args, name)
	if not at then
		return nil
	end
	table.remove(args, at)
	return if hasValue then table.remove(args, at) or stop(USAGE) else name
end

local allTests = takeOption("--all-tests", false) ~= nil
local configFile = takeOption("--config", true) or "luau-mutants.json"
local sampleText = takeOption("--sample", true)
local sampleCount = if sampleText then tonumber(sampleText) or stop(USAGE) else math.huge
local changedSince = takeOption("--changed-since", true)

local function readConfig(): Config
	if not fs.isFile(configFile) then
		stop(`there is no {configFile}`)
	end
	local config = serde.decode("json", fs.readFile(configFile))
	for _, key in { "sources", "list", "run", "mutant" } do
		if type(config[key]) ~= "table" or #config[key] == 0 then
			stop(`{configFile} has no list "{key}"`)
		end
	end
	return config
end
local config = readConfig()

local function isSource(path: string): boolean
	if not string.match(path, "%.luau$") or string.match(path, "%.spec%.luau$") then
		return false
	end
	for _, folder in config.sources do
		if string.sub(path, 1, #folder + 1) == folder .. "/" then
			return true
		end
	end
	return false
end

local function modulesUnder(path: string): { string }
	if not fs.isDir(path) then
		return { path }
	end
	local found = {}
	for _, name in fs.readDir(path) do
		local inside = `{path}/{name}`
		if fs.isDir(inside) then
			for _, module in modulesUnder(inside) do
				table.insert(found, module)
			end
		elseif isSource(inside) then
			table.insert(found, inside)
		end
	end
	return found
end

local function git(...: string): string
	local result = process.exec("git", { "-c", "core.quotePath=false", ... })
	if not result.ok then
		stop(result.stderr)
	end
	return result.stdout
end

local function changedPlaces(ref: string): { string }
	local fork = string.match(git("merge-base", ref, "HEAD"), "%S+") :: string
	local places = Plan.changedPlaces(
		git("diff", "--relative", "--unified=0", "--no-color", "--no-ext-diff", "--src-prefix=a/", "--dst-prefix=b/", fork)
	)
	for file in string.gmatch(git("ls-files", "--others", "--exclude-standard"), "[^\n]+") do
		table.insert(places, file)
	end
	local its = {}
	for _, place in places do
		if isSource((string.gsub(place, ":%d+%-%d+$", ""))) then
			table.insert(its, place)
		end
	end
	return its
end

local function jobCount(): number
	local wanted = tonumber(process.env.MUTANTS_JOBS)
	if wanted then
		return math.max(1, math.floor(wanted))
	end
	local found = process.exec("getconf", { "_NPROCESSORS_ONLN" })
	return if found.ok then tonumber(string.match(found.stdout, "%d+")) or 1 else 1
end
local JOBS = jobCount()
local TMP = string.match(process.exec("mktemp", { "-d" }).stdout, "%S+") or stop("no temporary folder could be made")

local function inParallel<T>(items: { T }, work: (T, number) -> ())
	local nextItem, running = 1, JOBS
	local failure: string? = nil
	for slot = 1, JOBS do
		task.spawn(function()
			while items[nextItem] and not failure do
				local item = items[nextItem]
				nextItem += 1
				local worked, message = pcall(work, item, slot)
				if not worked then
					failure = tostring(message)
				end
			end
			running -= 1
		end)
	end
	while running > 0 do
		task.wait(0.02)
	end
	if failure then
		error(failure, 0)
	end
end

local function runCommand(command: { string }, values: { [string]: string }, limitS: number?): (Found?, boolean)
	local out = values.out
	if fs.isFile(out) then
		fs.removeFile(out)
	end
	local words = {}
	for _, word in command do
		local filled = string.gsub(word, "{(%w+)}", values)
		table.insert(words, filled)
	end
	local child = process.create("sh", { "-c", 'echo $$; exec "$@"', "sh", table.unpack(words) })
	local pid = string.match(child.stdout:read() or "", "^%d+") or error("sh told no process id", 0)
	local timedOut = false
	local watch = if limitS
		then task.delay(limitS, function()
			timedOut = true
			process.exec("sh", { "-c", `kill -TERM {pid}` })
			task.wait(TIME_TO_END_S)
			pcall(child.kill, child)
		end)
		else nil
	task.spawn(function()
		while child.stderr:read() do
		end
	end)
	while child.stdout:read() do
	end
	child:status()
	if watch and not timedOut then
		task.cancel(watch)
	end
	return if fs.isFile(out) then serde.decode("json", fs.readFile(out)) else nil, timedOut
end

local function specsLoading(targets: Plan.Targets): ({ string }, { [string]: { string } })
	local shares, specs, modulesBySpec = {}, {}, {}
	for i = 1, JOBS do
		table.insert(shares, `{i}/{JOBS}`)
	end
	inParallel(shares, function(share, slot)
		local found = runCommand(config.list, { share = share, out = `{TMP}/loads-{slot}.json` })
		if not found or not found.modulesBySpec then
			error(`"list" told no modulesBySpec of {share}`, 0)
		end
		for spec, modules in found.modulesBySpec do
			modulesBySpec[spec] = modules
			for _, module in modules do
				if targets[module] then
					table.insert(specs, spec)
					break
				end
			end
		end
	end)
	table.sort(specs)
	return specs, modulesBySpec
end

local function unmutated(specs: { string }, targets: Plan.Targets): ({ Plan.SpecRun }, { string })
	local runs: { Plan.SpecRun }, failures = {}, {}
	local slowSpecs = {}
	local ownNames = {}
	for module in targets do
		ownNames[Plan.nameOf(module)] = true
	end
	inParallel(specs, function(spec, slot)
		local started = os.clock()
		local limitS = if allTests or ownNames[Plan.nameOf(spec)] then nil else SLOW_SPEC_S
		local found, timedOut = runCommand(config.run, { spec = spec, out = `{TMP}/unmutated-{slot}.json` }, limitS)
		if timedOut then
			table.insert(slowSpecs, spec)
		elseif not found or not found.failed or #found.failed > 0 then
			table.insert(failures, if found and found.failed then found.failed[1] else spec)
		else
			table.insert(runs, { path = spec, seconds = os.clock() - started, hits = found.hits or {} })
		end
	end)
	if #failures > 0 then
		error("These specs fail without a mutant too:\n" .. table.concat(failures, "\n"), 0)
	end
	if #slowSpecs > 0 then
		print(`{#slowSpecs} slow specs are left out (--all-tests takes them in)`)
	end
	return runs, slowSpecs
end

local function jobsOf(targets: Plan.Targets, runs: { Plan.SpecRun }, slowSpecsByModule: { [string]: { string } }): { Plan.Job }
	local jobs: { Plan.Job } = {}
	for module, lines in targets do
		local loaded = false
		for _, run in runs do
			loaded = loaded or run.hits[module] ~= nil
		end
		if not loaded then
			print(if slowSpecsByModule[module] then `only slow specs, all left out, load {module}: try --all-tests` else `no spec runs {module}`)
			continue
		end
		local source = fs.readFile(module)
		local mutants = Mutants.of(source, if lines == "whole" then nil else lines :: { Plan.Range })
		for _, mutant in Plan.sample(mutants, sampleCount) do
			if pcall(luau.compile, Mutants.apply(source, mutant)) then
				local specs = Plan.covering(runs, module, mutant.statementLine, allTests)
				table.insert(jobs, { module = module, mutant = mutant, source = source, specs = specs, outcome = "not covered" })
			end
		end
	end
	table.sort(jobs, function(a, b)
		return if a.module == b.module then a.mutant.at < b.mutant.at else a.module < b.module
	end)
	return jobs
end

local function judge(job: Plan.Job, slot: number)
	local file = `{TMP}/mutant-{slot}.luau`
	fs.writeFile(file, Mutants.apply(job.source, job.mutant))
	for _, spec in job.specs do
		local limitS = STARTING_S + TIMES_SLOWER_IS_HUNG * spec.seconds
		local values = { module = job.module, file = file, spec = spec.path, out = `{TMP}/mutant-{slot}.json` }
		local found, timedOut = runCommand(config.mutant, values, limitS)
		if timedOut then
			job.outcome = "timed out"
			return
		elseif not found or not found.failed or #found.failed > 0 then
			job.outcome = "killed"
			return
		end
		job.outcome = "survived"
	end
end

local function main()
	local places = if changedSince then changedPlaces(changedSince) else args
	if #places == 0 then
		if changedSince then
			print(`No module to mutate has changed since {changedSince}`)
			return
		end
		error(USAGE, 0)
	end
	local targets = Plan.targets(places, modulesUnder)
	for module in targets do
		if not fs.isFile(module) or not isSource(module) then
			error(`{module} is not a module of {table.concat(config.sources, ", ")}`, 0)
		end
	end
	local started = os.clock()
	local specs, modulesBySpec = specsLoading(targets)
	local runs, slowSpecs = unmutated(specs, targets)
	local slowSpecsByModule = Plan.slowSpecsByModule(slowSpecs, modulesBySpec)
	local jobs = jobsOf(targets, runs, slowSpecsByModule)
	local secondsAtMost = 0
	for _, job in jobs do
		for _, spec in job.specs do
			secondsAtMost += spec.seconds
		end
	end
	print(
		string.format(
			"plan: %d mutants against %d specs, %.0f min at most if none hangs (the specs alone took %.0f s)",
			#jobs,
			#runs,
			math.ceil(secondsAtMost / JOBS / 60),
			os.clock() - started
		)
	)
	local done = 0
	inParallel(jobs, function(job, slot)
		judge(job, slot)
		done += 1
		if done % 100 == 0 then
			stdio.ewrite(`{done}/{#jobs}\n`)
		end
	end)
	print(Plan.report(jobs, slowSpecsByModule))
end

local finished, failure = pcall(main)
fs.removeDir(TMP)
if not finished then
	stop(tostring(failure))
end
process.exit(0)
