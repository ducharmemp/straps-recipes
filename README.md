# straps-recipes

For Straps users who maintain project tools, `straps-recipes` tells the agent when the same three read tools recur in a project. **The plugin suggests proposing a tool or skill. It never installs a recipe or writes to `.straps.lua`.**

## Setup

Requires Neovim 0.11 or newer with LuaJIT, Straps with the contextual and authorization APIs, and the SQLite 3.24 or later shared library. SQLite 3.31 or later adds symlink refusal at open and the `trusted_schema` restriction. The flake pins compatible Straps revision `3c6712948e4674466d20d1e6f5348386452bdf6c`. Add this directory to Neovim's `runtimepath`. After Straps setup, call `require('straps_recipes').setup()` from trusted configuration. Loading the module alone does not enable the plugin.

When set, `STRAPS_RECIPES_SQLITE_LIB` names the SQLite library in every installation; it must be an absolute path, such as `/usr/lib/x86_64-linux-gnu/libsqlite3.so.0`. When it is unset, the flake's default package uses its packaged absolute library path, and an unpackaged installation asks the dynamic loader for `libsqlite3.so` (`libsqlite3.dylib` on macOS). Some distributions ship that file only in the SQLite development package; install that package or set the variable. When the library cannot load, the plugin makes no suggestions and reports no error.

For Nixvim, import `straps.nixvimModules.default` and `straps-recipes.nixvimModules.default`, then enable `plugins.straps.enable` and `plugins.straps-recipes.enable`. The recipes module calls setup.

The flake's per-system outputs (`packages`, `devShells`, `checks`) cover `x86_64-linux`, `aarch64-linux` and `aarch64-darwin`. The flake exports `packages.<system>.default`, `packages.<system>.straps-recipes`, `overlays.default`, `nixvimModules.default` and `nixvimModules.straps-recipes`.

## What the agent sees

The plugin appends a suggestion to the third result when two of the last 16 successful project runs contained the same sequence. Repetition within one run counts once. For example:

> [straps-recipes] grep → definition → read_file also occurred in two earlier successful runs in this project. If these steps serve the same purpose, consider proposing a tool in .straps.lua for the operation or a skill for when and how to use it.

The three names must differ. At observation time, each name must resolve to the default `grep`, `definition`, `read_file`, `glob`, or `symbols`. An observed failure, replacement tool, or other name breaks the sequence. Parallel callbacks can arrive in completion order, and denied calls may have no callback. **A match reports observed names; it does not establish a shared purpose or dependency.** Output guards still apply to the whole result.

Each run gets at most one suggestion. A proposed sequence stays suppressed until 16 successful project runs finish after the proposal. Cancelling the proposing run does not remove the suppression.

## History and scope

SQLite stores history through LuaJIT's foreign function interface (FFI) in `stdpath('state')/straps-recipes/history.sqlite3`. History persists across editor restarts and is shared by the user's Neovim processes that resolve the same `stdpath('state')`. It retains tool names, project roots, and run bookkeeping; it does not retain arguments or result content. Treat the state directory as private data. The store keeps the newest 16 successful runs per project and never evicts a project.

Sessions share history by canonical project root (nearest `.git`, `.jj`, `.straps.lua`, `.hg`, or `.svn`, otherwise the working directory). Only ordinary top-level sessions qualify. The effective working directory must match Neovim's global working directory, and the project root cannot be `/`. Child, spawn-gated, contextual, and authorization-managed sessions do not participate. A change of project or working directory observed during a run discards its pending evidence. The plugin tracks at most 128 concurrent runs; at capacity it skips new runs.

Storage errors suppress the suggestion for the rest of the run, or drop a completed run from history; they never change a tool result. A write lock held by another Neovim process for more than 250 ms counts as a storage error.

## Verification

Run these commands from this directory. The development shell sets `STRAPS_RECIPES_SQLITE_LIB` for the platform. `STRAPS_ROOT=../straps` tests against a sibling Straps checkout; without it, the shell uses the pinned Straps revision.

```sh
nix develop path:. --no-write-lock-file --command env STRAPS_ROOT=../straps bash tests/run.sh
nix develop path:. --no-write-lock-file --command env STRAPS_ROOT=../straps bash tests/run.sh --counterfactual
nix flake check path:. --no-write-lock-file
```

Each command prints `PASS` with an assertion count or `all checks passed!`. Without Nix, run `STRAPS_RECIPES_SQLITE_LIB=/absolute/path/to/libsqlite3.so STRAPS_ROOT=../straps bash tests/run.sh`.
