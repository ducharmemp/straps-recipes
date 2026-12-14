# Contributing to straps-recipes

## Run the tests

Run these commands from the repository root. The development shell sets `STRAPS_RECIPES_SQLITE_LIB` for the platform. `STRAPS_ROOT=../straps` tests against a sibling Straps checkout; without it, the shell uses the pinned Straps revision.

Known issue: a fixture in `tests/recipes_spec.lua` defines `tool.definition` without a `capability` field, and current Straps rejects a tool that does not declare one. Against a current Straps checkout (`STRAPS_ROOT=../straps`), `tests/run.sh` stops at `tests/recipes_spec.lua:151` with `straps.registry.define: tool.definition: declare exactly one of capability or capability_resolver`. Drop `env STRAPS_ROOT=../straps` from the first two commands below to run them against the pinned revision, where they pass.

```sh
nix develop path:. --no-write-lock-file --command env STRAPS_ROOT=../straps bash tests/run.sh
nix develop path:. --no-write-lock-file --command env STRAPS_ROOT=../straps bash tests/run.sh --counterfactual
nix flake check path:. --no-write-lock-file
```

Against the pinned Straps revision, each command prints `PASS` with an assertion count or `all checks passed!`.

Without Nix, point `STRAPS_ROOT` at a Straps checkout of the pinned revision `3c6712948e4674466d20d1e6f5348386452bdf6c`; a current checkout stops at the known issue above. Run:

```sh
STRAPS_RECIPES_SQLITE_LIB=/absolute/path/to/libsqlite3.so STRAPS_ROOT=/absolute/path/to/straps bash tests/run.sh
```

## Documentation

Behavior changes go in `doc/straps-recipes.txt` in the same change. Change `README.md` only when the change alters the pitch, the requirements, the install steps, the quick start, the headline features or a data disclosure; the README holds no full option reference, limits or edge cases. The flake's plugin package includes only `lua/` and `README.md`, so the help file is not in the Nix package until the flake's file set adds `./doc`.
