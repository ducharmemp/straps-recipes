{
  description = "Suggestions for recurring read-tool sequences in straps.nvim";
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/3ec636362e1816bc2f0888fa0fa2c69f1bc9e504";
  inputs.neovim-nightly-overlay.url = "github:nix-community/neovim-nightly-overlay/28cce910aab26a7b01f25205c1407b577f724acc";
  inputs.straps = { url = "github:ducharmemp/straps/e292ec864a5fffa4c90c5b565ef17818ea98738a"; flake = false; };
  inputs.nixvim.url = "github:nix-community/nixvim/453dc9c5037e6d1bec81d2a51ddacd58a2f44e9c";
  inputs.nixvim.inputs.nixpkgs.follows = "nixpkgs";
  outputs = { self, nixpkgs, nixvim, straps, ... }@inputs:
    let
      lib = nixpkgs.lib;
      systems = [ "x86_64-linux" "aarch64-linux" "aarch64-darwin" ];
      each = f: lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
      nightlyPackages = system: inputs.neovim-nightly-overlay.inputs.nixpkgs.legacyPackages.${system}.extend (_: _: {
        neovim-unwrapped = inputs.neovim-nightly-overlay.packages.${system}.default;
      });
      sqliteLibrary = pkgs: "${lib.getLib pkgs.sqlite}/lib/libsqlite3${pkgs.stdenv.hostPlatform.extensions.sharedLibrary}";
      pluginSource = lib.fileset.toSource { root = ./.; fileset = lib.fileset.unions [ ./lua ./doc ./README.md ./LICENSE ]; };
      strapsFlake = (import "${straps}/flake.nix").outputs { self = straps // strapsFlake; inherit nixpkgs; };
      mkPlugin = pkgs: pkgs.vimUtils.buildVimPlugin {
        pname = "straps-recipes";
        version = "dev";
        src = pluginSource;
        dependencies = [ strapsFlake.packages.${pkgs.stdenv.hostPlatform.system}.default ];
        postInstall = ''
          substituteInPlace "$out/lua/straps_recipes/store.lua" --replace-fail "or 'sqlite3'" "or '${sqliteLibrary pkgs}'"
        '';
        meta = { description = "Suggestions for recurring read-tool sequences in straps.nvim"; license = lib.licenses.mit; };
      };
      testPackages = pkgs: [ pkgs.neovim pkgs.bash pkgs.coreutils ];
      module = { lib, config, pkgs, ... }:
        let cfg = config.plugins.straps-recipes;
        in {
          options.plugins.straps-recipes = {
            enable = lib.mkEnableOption "recurring read-tool suggestions for straps";
            package = lib.mkOption { type = lib.types.package; default = mkPlugin pkgs; description = "The straps-recipes plugin package."; };
          };
          config = lib.mkIf cfg.enable {
            extraPlugins = [ cfg.package ];
            extraConfigLua = lib.mkAfter ''
              require("straps_recipes").setup()
            '';
          };
        };
    in {
      packages = each (pkgs: { default = mkPlugin pkgs; straps-recipes = mkPlugin pkgs; });
      overlays.default = final: prev: { vimPlugins = prev.vimPlugins // { straps-recipes = mkPlugin final; }; };
      nixvimModules = { default = module; straps-recipes = module; };
      devShells = each (pkgs: {
        default = pkgs.mkShell {
          packages = testPackages pkgs;
          STRAPS_ROOT = toString straps;
          STRAPS_RECIPES_SQLITE_LIB = sqliteLibrary pkgs;
        };
      });
      checks = lib.genAttrs systems (system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          mkTests = pkgs: pkgs.runCommand "straps-recipes-tests" { nativeBuildInputs = testPackages pkgs; } ''
            cp -r ${self} source
            chmod -R u+w source
            export HOME="$TMPDIR/home" STRAPS_ROOT=${straps} STRAPS_RECIPES_SQLITE_LIB=${sqliteLibrary pkgs}
            mkdir -p "$HOME"
            bash source/tests/run.sh --counterfactual
            touch "$out"
          '';
        in
        {
          tests = mkTests pkgs;
          nixvim-startup = let
            editor = nixvim.legacyPackages.${pkgs.stdenv.hostPlatform.system}.makeNixvim {
              imports = [ strapsFlake.nixvimModules.default module ];
              plugins.straps.enable = true;
              plugins.straps-recipes.enable = true;
              nixpkgs.source = nixpkgs;
            };
          in pkgs.runCommand "straps-recipes-nixvim-startup" { nativeBuildInputs = [ editor ]; } ''
            export HOME="$TMPDIR/home" XDG_STATE_HOME="$TMPDIR/state"
            mkdir -p "$HOME" "$TMPDIR/project"
            nvim --headless -c 'lua local ok, err = pcall(function() assert(#vim.api.nvim_get_runtime_file("doc/straps-recipes.txt", false) == 1, "help file missing from the package"); assert(require("straps.registry").get("hook.after_tool.recipes")); require("straps_recipes.store").commit(vim.env.TMPDIR .. "/project", {}); assert(vim.uv.fs_stat(vim.fn.stdpath("state") .. "/straps-recipes/history.sqlite3")) end); if not ok then print(err); vim.cmd("cquit 1") end' -c 'qa!'
            touch "$out"
          '';
        }
        // lib.optionalAttrs (inputs.neovim-nightly-overlay.packages ? ${system}) {
          tests-nightly = mkTests (nightlyPackages system);
        });
    };
}
