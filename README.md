# luau-mutants

Mutation tests for Luau, run on [Lune](https://github.com/lune-org/lune). Coverage tells which lines the tests run,
mutation tests whether they would notice a fault there: the code is broken on purpose, one place at a time (a mutant),
and the breaks no test fails for are listed as survived.

It works with any test runner that can tell, in a JSON file, which modules its specs load and which lines they run. A
mutant gets only the specs that run its line, the module's own first and then the quickest, until one fails. The files
on disk are never changed.

## Use

Lune and a Unix (`mktemp`, `getconf`) are needed, and git for `--changed-since`. From the project's root:

```sh
lune run luau-mutants/src/cli.luau src/Shop.luau            # a module
lune run luau-mutants/src/cli.luau src/Shop.luau:10-40      # its lines
lune run luau-mutants/src/cli.luau src/Shop                 # a folder
lune run luau-mutants/src/cli.luau --changed-since origin/main
```

- `--all-tests` gives each mutant every spec that runs its line: by default the slow specs (`SLOW_SPEC_S`) and those that
  do not fit in a mutant's time (`SPECS_A_MUTANT_S`) are left out. On a busy machine more specs are slow: the report
  names the slow ones that load a module whose mutants were not all caught.
- `--sample <n>` takes at most so many mutants of each module, spread over it, and the same ones every time: how well a
  whole program is tested, where all its mutants would take days.
- `--config <file>` names another settings file than `luau-mutants.json`.
- `MUTANTS_JOBS` in the environment sets how many run side by side, by default one for each processor.

A survivor is a question, not an error: add the test that tells it from the code, unless the two do the same. There is no
score to reach, and survivors do not make the command fail. What does is a spec that fails without a mutant, or settings
that are not right.

## Settings

`luau-mutants.json` tells where the code is and the commands of your test runner:

```json
{
  "sources": ["src"],
  "list": ["lune", "run", "tests/run.luau", "list", "{out}", "{share}"],
  "run": ["lune", "run", "tests/run.luau", "run", "{out}", "{spec}"],
  "mutant": ["lune", "run", "tests/run.luau", "mutant", "{out}", "{spec}", "{module}", "{file}"]
}
```

Each command writes JSON to the file `{out}`. Paths are from the project's root.

| Command | Does | Writes |
| --- | --- | --- |
| `list` | loads every n-th spec from the i-th (`{share}` is `i/n`), without running the tests | `{"modulesBySpec": {"<spec>": ["<module>"]}}` |
| `run` | runs the spec and counts the lines it runs | `{"failed": ["<test>"], "hits": {"<module>": {"<line>": <count>}}}` |
| `mutant` | runs the spec with the text of `{file}` in place of `{module}`'s, and may stop at the first failure | `{"failed": ["<test>"]}` |

A runner that takes too long gets a SIGTERM, on which it must end the processes it has started, and is killed soon after.
A runner that ends without writing the file has failed: the mutant broke it. Lines are counted for the statements that
begin one. `src/instrument.luau` puts such counters into a source, and `example/tests/run.luau` is a whole runner that
uses it.

## Modules

- `src/mutants.luau`: the mutants of a source. `Mutants.of(source, lines)` and `Mutants.apply(source, mutant)` use no Lune
  library, so they work in other tools too.
- `src/tokens.luau`: the source's tokens, and which of them begin a statement.
- `src/instrument.luau`: line counters for coverage.
- `src/plan.luau`: what to mutate, which specs to run on it, and the report.
- `src/cli.luau`: the command.

## Tests

```sh
lune run tests/run.luau
docker build -t luau-mutants . && docker run --rm luau-mutants
```

## Licence

MIT.
