local Tokens = require("./tokens")

local function instrument(source: string, counter: string): (string, { number })
	local parts, lines = {}, {}
	local from = 1
	for _, token in Tokens.statementStarts(Tokens.tokenize(source)) do
		table.insert(parts, string.sub(source, from, token.at - 1))
		table.insert(parts, `{counter}[{token.line}]+=1;`)
		table.insert(lines, token.line)
		from = token.at
	end
	table.insert(parts, string.sub(source, from))
	return table.concat(parts), lines
end

return instrument
