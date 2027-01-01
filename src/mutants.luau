local Tokens = require("./tokens")

type Token = Tokens.Token
type Lines = { from: number, to: number }

export type Mutant = {
	at: number,
	length: number,
	line: number,
	original: string,
	replacement: string,
	statementLine: number,
}

local NO_STATEMENT = 0

local OTHER_OPERATORS: { [string]: { string } } = {
	["=="] = { "~=" },
	["~="] = { "==" },
	["<"] = { "<=", ">=" },
	["<="] = { "<", ">" },
	[">"] = { ">=", "<=" },
	[">="] = { ">", "<" },
	["+"] = { "-" },
	["-"] = { "+" },
	["*"] = { "/" },
	["/"] = { "*" },
	["//"] = { "*" },
	["%"] = { "*" },
	["^"] = { "*" },
	["+="] = { "-=" },
	["-="] = { "+=" },
	["*="] = { "/=" },
	["/="] = { "*=" },
	["//="] = { "*=" },
	["%="] = { "*=" },
}

local OTHER_KEYWORDS: { [string]: { string } } = {
	["and"] = { "or" },
	["or"] = { "and" },
	["not"] = { "" },
	["true"] = { "false" },
	["false"] = { "true" },
}

local CONDITIONS: { [string]: { closedBy: string, replacements: { string } } } = {
	["if"] = { closedBy = "then", replacements = { "true", "false" } },
	["elseif"] = { closedBy = "then", replacements = { "true", "false" } },
	["while"] = { closedBy = "do", replacements = { "false" } },
}

local OTHER_MATH: { [string]: string } = {
	min = "max",
	max = "min",
	floor = "ceil",
	ceil = "floor",
	round = "floor",
	sin = "cos",
	cos = "sin",
}

local COUNTING_NEIGHBOURS = { ["+"] = true, ["-"] = true, ["<"] = true, ["<="] = true, [">"] = true, [">="] = true, ["=="] = true, ["~="] = true }
local UNCHANGED_RETURNS = { [""] = true, [";"] = true, ["nil"] = true, ["true"] = true, ["false"] = true }

local OPENING = { ["("] = true, ["["] = true, ["{"] = true, ["function"] = true, ["do"] = true, ["if"] = true, ["repeat"] = true }
local CLOSING = { [")"] = true, ["]"] = true, ["}"] = true, ["end"] = true, ["until"] = true }
local BLOCK_END = { ["end"] = true, ["else"] = true, ["elseif"] = true, ["until"] = true }
local VALUE_KEYWORDS = { ["end"] = true, ["true"] = true, ["false"] = true, ["nil"] = true }
local BEFORE_EXPRESSION =
	{ ["return"] = true, ["and"] = true, ["or"] = true, ["not"] = true, ["until"] = true, ["while"] = true, ["if"] = true, ["elseif"] = true, ["in"] = true }
local NOT_REMOVED = { type = true, export = true, print = true, warn = true }

local function endsValue(token: Token?): boolean
	if not token then
		return false
	elseif token.kind == "keyword" then
		return VALUE_KEYWORDS[token.value] == true
	elseif token.kind == "op" then
		return token.value == ")" or token.value == "]" or token.value == "}" or token.value == "..."
	end
	return token.kind ~= "attribute"
end

local function conditionEnd(tokens: { Token }, from: number, closedBy: string): number?
	local brackets, innerIfs = 0, 0
	for k = from, #tokens do
		local token = tokens[k]
		local value = token.value
		if token.kind == "op" and (value == "(" or value == "[" or value == "{") then
			brackets += 1
		elseif token.kind == "op" and (value == ")" or value == "]" or value == "}") then
			brackets -= 1
		elseif token.kind == "keyword" and brackets == 0 then
			if value == closedBy and innerIfs == 0 then
				return k
			elseif value == "if" then
				innerIfs += 1
			elseif value == "then" then
				innerIfs -= 1
			end
		end
	end
	return nil
end

local function beginsExpression(tokens: { Token }, k: number): boolean
	local previous = tokens[k - 1]
	if not previous then
		return false
	elseif previous.kind == "keyword" then
		return BEFORE_EXPRESSION[previous.value] == true
	end
	return previous.kind == "op" and previous.value ~= ";" and not endsValue(previous)
end

local function nesting(tokens: { Token }, k: number): number
	local token = tokens[k]
	if token.kind ~= "op" and token.kind ~= "keyword" then
		return 0
	elseif OPENING[token.value] then
		return if token.value == "if" and beginsExpression(tokens, k) then 0 else 1
	end
	return if CLOSING[token.value] then -1 else 0
end

local function statementEnd(tokens: { Token }, from: number, starts: { [Token]: boolean }): number
	local depth, expressionIfs = 0, 0
	for k = from, #tokens do
		local token = tokens[k]
		if k > from and depth == 0 then
			if starts[token] then
				return k
			elseif token.kind == "keyword" and BLOCK_END[token.value] then
				if expressionIfs == 0 then
					return k
				elseif token.value == "else" then
					expressionIfs -= 1
				end
			elseif token.kind == "keyword" and token.value == "if" then
				expressionIfs += 1
			end
		end
		depth += nesting(tokens, k)
	end
	return #tokens + 1
end

local function textBefore(source: string, from: number, nextToken: Token?): string
	local stop = if nextToken then nextToken.at - 1 else #source
	return (string.gsub(string.sub(source, from, stop), "%s+$", ""))
end

local function isOp(token: Token?, value: string): boolean
	return token ~= nil and token.kind == "op" and token.value == value
end

local function depthChange(token: Token): number
	if token.kind ~= "op" then
		return 0
	elseif token.value == "(" or token.value == "[" or token.value == "{" then
		return 1
	end
	return if token.value == ")" or token.value == "]" or token.value == "}" then -1 else 0
end

local function changesNothing(tokens: { Token }, k: number, other: string): boolean
	local neutral = if tokens[k].value == "+" or tokens[k].value == "-" then "0" else "1"
	local sameKind = if neutral == "0" then other == "+" or other == "-" else other == "*" or other == "/"
	local right = tokens[k + 1]
	local after = tokens[k + 2]
	local bindsTighter = after ~= nil and after.kind == "op" and (after.value == "^" or after.value == "*" or after.value == "/" or after.value == "//" or after.value == "%")
	return sameKind and right ~= nil and right.kind == "number" and right.value == neutral and not bindsTighter
end

local function isCounting(tokens: { Token }, k: number): boolean
	local previous, following = tokens[k - 1], tokens[k + 1]
	if isOp(previous, "[") and isOp(following, "]") then
		return true
	end
	local afterOperator = previous ~= nil and previous.kind == "op" and COUNTING_NEIGHBOURS[previous.value] and endsValue(tokens[k - 2])
	return afterOperator or (following ~= nil and following.kind == "op" and COUNTING_NEIGHBOURS[following.value] == true)
end

local function numericForLimits(tokens: { Token }, k: number): (number?, number?, number?)
	local first: number?, second: number? = nil, nil
	local depth = 0
	for j = k + 1, #tokens do
		local token = tokens[j]
		if depth == 0 then
			if token.kind == "keyword" and (token.value == "in" or token.value == "do") then
				return first, second, if token.value == "do" then j else nil
			elseif not first and isOp(token, "=") then
				first = j + 1
			elseif first and isOp(token, ",") then
				if second then
					return first, second, j
				end
				second = j + 1
			end
		end
		depth += depthChange(token)
	end
	return nil, nil, nil
end

local function pathStart(tokens: { Token }, last: number): number?
	local k = last
	while tokens[k] and tokens[k].kind == "name" and isOp(tokens[k - 1], ".") do
		k -= 2
	end
	if not tokens[k] or tokens[k].kind ~= "name" then
		return nil
	end
	local before = tokens[k - 1]
	local onItsOwn = before == nil
		or (before.kind == "keyword" and not VALUE_KEYWORDS[before.value] and before.value ~= "not")
		or isOp(before, "(")
		or isOp(before, "{")
		or isOp(before, "[")
		or isOp(before, ",")
		or isOp(before, "=")
	return if onItsOwn then k else nil
end

local function nilGuardStart(tokens: { Token }, andAt: number): number?
	local last = andAt - 1
	if tokens[last] and tokens[last].value == "nil" and isOp(tokens[last - 1], "~=") then
		last -= 2
	end
	local start = pathStart(tokens, last)
	if not start then
		return nil
	end
	for offset = 0, last - start do
		local guarded = tokens[andAt + 1 + offset]
		if not guarded or guarded.value ~= tokens[start + offset].value then
			return nil
		end
	end
	return start
end

local function defaultEnd(tokens: { Token }, orAt: number): number?
	local first, second = tokens[orAt + 1], tokens[orAt + 2]
	local stop: number? = nil
	if isOp(first, "{") and isOp(second, "}") then
		stop = orAt + 3
	elseif first and (first.kind == "number" or first.kind == "string") then
		stop = orAt + 2
	end
	local after = if stop then tokens[stop] else nil
	local continues = after ~= nil and after.kind == "op" and depthChange(after) >= 0 and after.value ~= "," and after.value ~= ";"
	return if continues then nil else stop
end

local Mutants = { NO_STATEMENT = NO_STATEMENT }

function Mutants.of(source: string, lines: { Lines }?): { Mutant }
	local tokens = Tokens.tokenize(source)
	local starts: { [Token]: boolean } = {}
	for _, token in Tokens.statementStarts(tokens) do
		starts[token] = true
	end
	local mutants: { Mutant } = {}
	local made: { [string]: boolean } = {}
	local statementLine = NO_STATEMENT

	local function add(token: Token, original: string, replacement: string)
		local wanted = lines == nil
		for _, range in lines or {} do
			wanted = wanted or (token.line >= range.from and token.line <= range.to)
		end
		local key = `{token.at} {#original} {replacement}`
		if wanted and original ~= replacement and not made[key] then
			made[key] = true
			table.insert(mutants, {
				at = token.at,
				length = #original,
				line = token.line,
				original = original,
				replacement = replacement,
				statementLine = statementLine,
			})
		end
	end

	local outerStatementLines: { number } = {}
	for k, token in tokens do
		local nested = nesting(tokens, k)
		if nested < 0 then
			statementLine = table.remove(outerStatementLines) or NO_STATEMENT
		elseif token.kind == "keyword" and token.value == "elseif" then
			statementLine = outerStatementLines[#outerStatementLines] or statementLine
		end
		if starts[token] then
			statementLine = token.line
			if (token.kind == "name" and not NOT_REMOVED[token.value]) or token.value == "break" then
				add(token, textBefore(source, token.at, tokens[statementEnd(tokens, k, starts)]), "")
			end
		end
		if token.kind == "number" and string.match(token.value, "^[012]$") and isCounting(tokens, k) then
			add(token, token.value, tostring((tonumber(token.value) :: number) + 1))
		elseif token.kind == "name" and token.value == "math" and isOp(tokens[k + 1], ".") and tokens[k + 2] then
			local name = tokens[k + 2].value
			if OTHER_MATH[name] then
				add(token, "math." .. name, "math." .. OTHER_MATH[name])
			elseif name == "abs" and isOp(tokens[k + 3], "(") then
				add(token, "math.abs", "")
			end
		end
		if token.kind == "op" then
			local unary = not endsValue(tokens[k - 1])
			if token.value == "-" and unary then
				add(token, "-", "")
			else
				for _, other in OTHER_OPERATORS[token.value] or {} do
					if not changesNothing(tokens, k, other) then
						add(token, token.value, other)
					end
				end
			end
		elseif token.kind == "keyword" then
			for _, other in OTHER_KEYWORDS[token.value] or {} do
				add(token, token.value, other)
			end
			if token.value == "return" and #outerStatementLines > 0 and tokens[k + 1] then
				local text = textBefore(source, tokens[k + 1].at, tokens[statementEnd(tokens, k, starts)])
				if not UNCHANGED_RETURNS[text] and not BLOCK_END[tokens[k + 1].value] then
					add(tokens[k + 1], text, "nil")
				end
			elseif token.value == "for" then
				local _, second, stop = numericForLimits(tokens, k)
				if second and stop then
					local limit = textBefore(source, tokens[second].at, tokens[stop])
					add(tokens[second], limit, `({limit}) - 1`)
				end
			elseif token.value == "and" then
				local start = nilGuardStart(tokens, k)
				if start and tokens[k + 1] then
					add(tokens[start], string.sub(source, tokens[start].at, tokens[k + 1].at - 1), "")
				end
			elseif token.value == "or" then
				local stop = defaultEnd(tokens, k)
				if stop then
					add(token, textBefore(source, token.at, tokens[stop]), "")
				end
			end
			local condition = CONDITIONS[token.value]
			local first = tokens[k + 1]
			local close = if condition then conditionEnd(tokens, k + 1, condition.closedBy) else nil
			if condition and first and close then
				local text = textBefore(source, first.at, tokens[close])
				for _, replacement in condition.replacements do
					if not OTHER_KEYWORDS[text] then
						add(first, text, replacement)
					end
				end
			end
		end
		if nested > 0 then
			table.insert(outerStatementLines, statementLine)
		end
	end
	return mutants
end

function Mutants.apply(source: string, mutant: Mutant): string
	return string.sub(source, 1, mutant.at - 1) .. mutant.replacement .. string.sub(source, mutant.at + mutant.length)
end

return Mutants
