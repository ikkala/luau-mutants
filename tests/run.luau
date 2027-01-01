local process = require("@lune/process")

local Check = require("./check")
require("./instrument.spec")
require("./mutants.spec")
require("./plan.spec")
require("./cli.spec")

for _, failure in Check.failed do
	print("FAIL " .. failure)
end
print(`{Check.passed} passed, {#Check.failed} failed`)
process.exit(if #Check.failed > 0 then 1 else 0)
