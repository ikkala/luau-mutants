local KEYWORDS = {}
for _, word in
	{
		"and", "break", "do", "else", "elseif", "end", "false", "for", "function", "if", "in", "local", "nil",
		"not", "or", "repeat", "return", "then", "true", "until", "while",
	}
do
	KEYWORDS[word] = true
end
local STATEMENT_KEYWORDS = {
	["local"] = true,
	["function"] = true,
	["if"] = true,
	["for"] = true,
	["while"] = true,
	["repeat"] = true,
	["return"] = true,
	["break"] = true,
}
local ENDING_KEYWORDS = {
	["end"] = true,
	["true"] = true,
	["false"] = true,
	["nil"] = true,
	["break"] = true,
	["do"] = true,
	["repeat"] = true,
}

local OPERATORS = { "...", "..=", "//=", "..", "::", "->", "==", "~=", "<=", ">=", "+=", "-=", "*=", "/=", "%=", "^=", "//" }

export type Token = {
	kind: "name" | "keyword" | "number" | "string" | "op" | "attribute",
	value: string,
	at: number,
	line: number,
	firstOnLine: boolean,
}

local function tokenize(source: string): { Token }
	local tokens: { Token } = {}
	local i, line = 1, 1
	local lineOfLast = 0
	local n = #source

	local function newlines(from: number, to: number)
		local _, count = string.gsub(string.sub(source, from, to), "\n", "")
		line += count
	end

	local function add(kind, value, at, startLine)
		table.insert(tokens, { kind = kind, value = value, at = at, line = startLine, firstOnLine = startLine ~= lineOfLast })
		lineOfLast = startLine
	end
	local function longBracket(at: number): number?
		local equals = string.match(source, "^%[(=*)%[", at)
		if not equals then
			return nil
		end
		local _, close = string.find(source, "]" .. equals .. "]", at, true)
		return close or n
	end
	local function quoted(at: number): number
		local quote = string.sub(source, at, at)
		local j = at + 1
		while j <= n do
			local c = string.sub(source, j, j)
			if c == "\\" then
				j += 2
			elseif c == quote or c == "\n" then
				return j
			else
				j += 1
			end
		end
		return n
	end

	local skipCode: (number) -> number
	local function interpolated(at: number): number
		local j = at + 1
		while j <= n do
			local c = string.sub(source, j, j)
			if c == "\\" then
				j += 2
			elseif c == "`" then
				return j
			elseif c == "{" then
				j = skipCode(j + 1) + 1
			else
				j += 1
			end
		end
		return n
	end
	function skipCode(j: number): number
		local depth = 0
		while j <= n do
			local c = string.sub(source, j, j)
			if c == "{" then
				depth += 1
				j += 1
			elseif c == "}" then
				if depth == 0 then
					return j
				end
				depth -= 1
				j += 1
			elseif c == '"' or c == "'" then
				j = quoted(j) + 1
			elseif c == "`" then
				j = interpolated(j) + 1
			elseif c == "[" and longBracket(j) then
				j = (longBracket(j) :: number) + 1
			else
				j += 1
			end
		end
		return n
	end

	while i <= n do
		local c = string.sub(source, i, i)
		if c == "\n" then
			line += 1
			i += 1
		elseif string.match(c, "%s") then
			i += 1
		elseif string.sub(source, i, i + 1) == "--" then
			local close = longBracket(i + 2)
			local stop = close or (string.find(source, "\n", i, true) or n + 1) - 1
			newlines(i, stop)
			i = stop + 1
		elseif string.match(c, "[%a_]") then
			local word = string.match(source, "^[%w_]+", i) :: string
			add(if KEYWORDS[word] then "keyword" else "name", word, i, line)
			i += #word
		elseif string.match(c, "%d") or (c == "." and string.match(source, "^%.%d", i)) then
			local j = i
			while j <= n do
				if string.match(source, "^[eEpP][%+%-]%d", j) then
					j += 2
				elseif string.match(source, "^[%w_%.]", j) then
					j += 1
				else
					break
				end
			end
			add("number", string.sub(source, i, j - 1), i, line)
			i = j
		elseif c == '"' or c == "'" or c == "`" or (c == "[" and longBracket(i)) then
			local stop = if c == "`" then interpolated(i) elseif c == "[" then longBracket(i) :: number else quoted(i)
			add("string", "", i, line)
			newlines(i, stop)
			lineOfLast = line
			i = stop + 1
		elseif c == "@" then
			local word = string.match(source, "^@[%w_]*", i) :: string
			add("attribute", word, i, line)
			i += #word
		else
			local op = c
			for _, candidate in OPERATORS do
				if string.sub(source, i, i + #candidate - 1) == candidate then
					op = candidate
					break
				end
			end
			add("op", op, i, line)
			i += #op
		end
	end
	return tokens
end
local function statementStarts(tokens: { Token }): { Token }
	local stack: { any } = {}
	local starts = {}
	local open = true

	for _, token in tokens do
		local top = stack[#stack]
		local begins = token.kind == "name" or (token.kind == "keyword" and STATEMENT_KEYWORDS[token.value])
		if token.firstOnLine and open and begins and top ~= "bracket" and not (type(top) == "table" and top.expression) then
			table.insert(starts, token)
		end

		local value = token.value
		if token.kind == "keyword" then
			if value == "function" or value == "do" or value == "repeat" then
				table.insert(stack, "block")
			elseif value == "until" or value == "end" then
				table.remove(stack)
			elseif value == "if" then
				table.insert(stack, { expression = not open })
			end
			if value == "then" or value == "else" then
				local expression = type(top) == "table" and top.expression
				open = not expression
				if value == "else" and expression then
					table.remove(stack)
				end
			else
				open = ENDING_KEYWORDS[value] == true
			end
		elseif token.kind == "op" then
			if value == "(" or value == "[" or value == "{" then
				table.insert(stack, "bracket")
			elseif value == ")" or value == "]" or value == "}" then
				table.remove(stack)
			end
			open = value == ")" or value == "]" or value == "}" or value == ";" or value == "..."
		else
			open = token.kind ~= "attribute"
		end
	end
	return starts
end

return { tokenize = tokenize, statementStarts = statementStarts }
