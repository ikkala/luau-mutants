local serde = require("@lune/serde")

local Check = { passed = 0, failed = {} :: { string } }

function Check.ok(value: any, message: string?)
	if not value then
		error(message or "not so", 2)
	end
end

function Check.eq(got: any, expected: any)
	local gotText, expectedText = serde.encode("json", { got }), serde.encode("json", { expected })
	if gotText ~= expectedText then
		error(`expected {expectedText}, got {gotText}`, 2)
	end
end

function Check.test(name: string, run: () -> ())
	local worked, message = pcall(run)
	if worked then
		Check.passed += 1
	else
		table.insert(Check.failed, `{name}\n    {message}`)
	end
end

return Check
