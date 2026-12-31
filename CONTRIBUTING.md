# Contributing to straps-recipes

## Run the tests

Run these commands from the repository root. The development shell sets `STRAPS_RECIPES_SQLITE_LIB` for the platform. `STRAPS_ROOT=../straps` tests against a sibling Straps checkout; without it, the shell uses the pinned Straps revision.

```sh
nix develop path:. --no-write-lock-file --command env STRAPS_ROOT=../straps bash tests/run.sh
nix develop path:. --no-write-lock-file --command env STRAPS_ROOT=../straps bash tests/run.sh --counterfactual
nix flake check path:. --no-write-lock-file
```

Each command prints `PASS` with an assertion count or `all checks passed!`.

The `tests-nightly` check runs the same tests on the Neovim nightly that `flake.lock` pins, on every system that the flake supports. A weekly CI run uses the newest nightly.

Without Nix, point `STRAPS_ROOT` at a Straps checkout. Run:

```sh
STRAPS_RECIPES_SQLITE_LIB=/absolute/path/to/libsqlite3.so STRAPS_ROOT=/absolute/path/to/straps bash tests/run.sh
```

## Documentation

Behavior changes go in `doc/straps-recipes.txt` in the same change. Change `README.md` only when the change alters the pitch, the requirements, the install steps, the quick start, the headline features or a data disclosure; the README holds no full option reference, limits or edge cases.
