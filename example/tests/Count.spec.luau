local countdown = use("src/Count.luau")
assert(table.concat(countdown(3), " ") == "3 2 1")
assert(#countdown(0) == 0)
