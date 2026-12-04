# straps-recipes

For Straps users who maintain project tools, `straps-recipes` tells the agent when the same three read tools recur in a project. **The plugin suggests proposing a tool or skill. It never installs a recipe or writes to `.straps.lua`.**

## Setup

Add this directory to Neovim's `runtimepath`. After Straps setup, call `require('straps_recipes').setup()` from trusted configuration. Loading the module alone does not enable the plugin.

## What the agent sees

The plugin appends a suggestion to the third result when two of the last 16 successful project runs contained the same sequence. Repetition within one run counts once. For example:

> [straps-recipes] grep → definition → read_file also occurred in two earlier successful runs in this project. If these steps serve the same purpose, consider proposing a tool in .straps.lua for the operation or a skill for when and how to use it.

The three names must differ. At observation time, each name must resolve to the default `grep`, `definition`, `read_file`, `glob`, or `symbols`. An observed failure, replacement tool, or other name breaks the sequence. Parallel callbacks can arrive in completion order, and denied calls may have no callback. **A match reports observed names; it does not establish a shared purpose or dependency.** Output guards still apply to the whole result.

Each run gets at most one suggestion. A proposed sequence stays suppressed until 16 successful project runs finish after the proposal. Cancelling the proposing run does not remove the suppression.

## History and scope

History stays in memory for the current Neovim process. It retains tool names, project identifiers, and run bookkeeping; it does not retain arguments or result content. Sessions share history by canonical project root (nearest `.git`, `.jj`, `.straps.lua`, `.hg`, or `.svn`, otherwise the working directory).

Only ordinary top-level sessions qualify. The effective working directory must match Neovim's global working directory, and the project root cannot be `/`. Child, spawn-gated, contextual, and authorization-managed sessions do not participate. A change of project or working directory observed during a run discards its pending evidence. The plugin tracks at most 128 projects and 128 concurrent runs; at capacity it skips new entries rather than evicting existing history.

## Verification

From the workspace containing the `straps` and `straps-recipes` directories, run `bash straps-recipes/tests/run.sh`.
