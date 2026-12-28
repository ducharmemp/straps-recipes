# straps-recipes

Adds a note asking the agent to propose a project tool or skill when it uses the same sequence of three different search or read tools across runs. An extension for [Straps](https://github.com/ducharmemp/straps).

The search or read tools it watches are `grep`, `glob`, `definition`, `symbols` and `read_file`. A call to any other tool, or a failed call, breaks a sequence. A run is the agent's work on one message you send. A run succeeds when Straps ends it normally; cancelled, failed, stalled and turn-limited runs do not count. When the agent makes three consecutive calls to three different watched tools, in the same order as in two of the project's last 16 successful runs, the extension appends one line to the third tool result:

```text
[straps-recipes] grep → definition → read_file also occurred in two earlier successful runs in this project. If these steps serve the same purpose, consider proposing a tool in .straps.lua for the operation or a skill for when and how to use it.
```

The agent can then propose a recipe for the repeated steps: a project tool in `.straps.lua`, or a skill (stored instructions the agent loads by name; see `:help straps-skills`). A project tool does the three steps in one call; a skill tells the agent when and how to run them. You decide whether to accept it. **The extension only suggests. It never installs a recipe and never writes to `.straps.lua`.**

straps-recipes makes no network requests of its own. Straps sends the suggestion line this extension adds to a tool result to your session's provider with the rest of the session; the extension sends nothing else and costs nothing on its own. It keeps tool names, project roots, a number for each run and the sequences it has already suggested in SQLite at `stdpath('state')/straps-recipes/history.sqlite3`; see `:help straps-recipes-data`.

## Requirements

Neovim 0.11 or newer with LuaJIT, Straps, and the SQLite 3.24 or later shared library.

## Install

Included in [straps-suite](https://github.com/ducharmemp/straps-suite) as `extensions.recipes`.

## Quick start

Work in a project as usual. When the agent calls three different watched tools in a row, in the same order as in two of the project's last 16 successful runs, the third call's result ends with a `[straps-recipes]` line like the one above.

## Standalone install

lazy.nvim:

```lua
{
  'ducharmemp/straps-recipes',
  lazy = false,
  dependencies = { 'ducharmemp/straps' },
  main = 'straps_recipes',
  opts = {},
}
```

Keep your Straps spec with its `setup()` call; lazy.nvim runs it before this extension's setup.

vim.pack (requires Neovim 0.12):

```lua
vim.pack.add({
  'https://github.com/ducharmemp/straps',
  'https://github.com/ducharmemp/straps-recipes',
})
require('straps').setup()
require('straps_recipes').setup()
```

Nixvim flake inputs:

```nix
{
  inputs.straps.url = "github:ducharmemp/straps";
  inputs.straps-recipes.url = "github:ducharmemp/straps-recipes";
}
```

Nixvim configuration:

```nix
{
  imports = [
    inputs.straps.nixvimModules.default
    inputs.straps-recipes.nixvimModules.default
  ];
  plugins.straps.enable = true;
  plugins.straps-recipes.enable = true;
}
```

If the SQLite library is not where the dynamic loader finds it, set `STRAPS_RECIPES_SQLITE_LIB` to its absolute path; see `:help STRAPS_RECIPES_SQLITE_LIB`.

## Configuration

`setup()` takes no options.

## Documentation

`:help straps-recipes` covers the suggestion text, which sessions take part, the stored data and troubleshooting.

## Development

See [CONTRIBUTING.md](CONTRIBUTING.md) for the test commands.

## License

MIT. See [LICENSE](LICENSE).
