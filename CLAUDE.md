# luau-mutants

Mutation tests for Luau. README.md says what it does, how it is used and which module does what.

- Run `lune run tests/run.luau` (or its container, README "Tests") after every change. Every mutant made must compile, and
  a new kind of mutant comes with a spec that shows it and one that shows where it is not made.
- This is a general tool: it names no project that uses it.
- No new comments: what a thing is, and its unit, goes into its name or type. The README restates no constant's value.
