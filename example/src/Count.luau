local function countdown(from: number): { number }
	local found = {}
	while from > 0 do
		table.insert(found, from)
		from -= 1
	end
	return found
end

return countdown
