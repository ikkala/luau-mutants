local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local serde = require("@lune/serde")

local instrument = require("../../src/instrument")

local mode, out = process.args[1], process.args[2]

local function runSpec(spec: string, replacedModule: string?, replacement: string?): ({ string }, { [string]: { [string]: number } })
	local hits = {}
	local function load(path: string, environment: { [string]: any })
		local source = fs.readFile(if path == replacedModule then replacement :: string else path)
		return luau.load(source, { debugName = path, environment = environment })()
	end
	local function use(path: string)
		if path == replacedModule then
			return load(path, {})
		end
		local code, lines = instrument(fs.readFile(path), "__hits")
		local counts = {}
		for _, line in lines do
			counts[line] = 0
		end
		local result = luau.load(code, { debugName = path, environment = { __hits = counts } })()
		hits[path] = counts
		return result
	end
	local passed, message = pcall(load, spec, { use = use })
	local told = {}
	for path, counts in hits do
		told[path] = {}
		for line, count in counts do
			told[path][tostring(line)] = count
		end
	end
	return if passed then {} else { `{spec}: {message}` }, told
end

if mode == "list" then
	local index, count = string.match(process.args[3], "^(%d+)/(%d+)$")
	local modulesBySpec = {}
	local specs = {}
	for _, name in fs.readDir("tests") do
		if string.match(name, "%.spec%.luau$") then
			table.insert(specs, `tests/{name}`)
		end
	end
	table.sort(specs)
	for k = tonumber(index) :: number, #specs, tonumber(count) :: number do
		modulesBySpec[specs[k]] = {}
		for module in string.gmatch(fs.readFile(specs[k]), 'use%("([^"]+)"%)') do
			table.insert(modulesBySpec[specs[k]], module)
		end
	end
	fs.writeFile(out, serde.encode("json", { modulesBySpec = modulesBySpec }))
else
	local failed, hits = runSpec(process.args[3], process.args[4], process.args[5])
	fs.writeFile(out, serde.encode("json", { failed = failed, hits = hits }))
end
