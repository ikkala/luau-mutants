local Price = use("src/Price.luau")
assert(Price.withDiscount(2, 3) == 6)
assert(Price.withDiscount(1, 100) == 90)
