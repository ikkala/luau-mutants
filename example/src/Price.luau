local Price = {}
function Price.withDiscount(price: number, count: number): number
	if count >= 10 then
		return price * count * 0.9
	end
	return price * count
end
function Price.rounded(price: number): number
	return math.floor(price + 0.5)
end
return Price
