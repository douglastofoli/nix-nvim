{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf getAttr;
in {
  perSystem = {
    pkgs,
    inputs',
    ...
  }: let
    cfg = config.flake.nixNvim;
    pkgsStable =
      inputs'.nixpkgs-stable.legacyPackages
          or (throw "nixpkgs-stable input required for nvim-treesitter");

    plugins =
      map (
        name:
          if name == "nvim-treesitter"
          then
            if cfg.treesitter.withAllGrammars
            then pkgsStable.vimPlugins.nvim-treesitter.withAllGrammars
            else let
              parserAttrs = pkgsStable.vimPlugins.nvim-treesitter.builtGrammars;
              selectedParsers = map (parser: getAttr parser parserAttrs) cfg.treesitter.grammars;
            in
              if selectedParsers == []
              then pkgsStable.vimPlugins.nvim-treesitter
              else pkgsStable.vimPlugins.nvim-treesitter.withPlugins (_: selectedParsers)
          else getAttr name pkgs.vimPlugins
      )
      cfg.pluginNames;

    runtimeDeps = map (name: lib.getAttrFromPath (lib.splitString "." name) pkgs) cfg.extraPackageNames;
    extraPath = lib.makeBinPath (runtimeDeps ++ cfg.extraPackages);

    # Init Lua order: base → plugins → keymaps → autocmds
    safeLuaHelpers = ''
      _G.NixNvim = _G.NixNvim or {}
      function _G.NixNvim.safe_require(name)
        local ok, mod = pcall(require, name)
        if ok then
          return mod
        end
        vim.schedule(function()
          vim.notify("nix-nvim: optional module '" .. name .. "' unavailable: " .. tostring(mod), vim.log.levels.WARN)
        end)
        return nil
      end
      function _G.NixNvim.require_plugin(name)
        local ok, mod = pcall(require, name)
        if not ok then
          error("nix-nvim: required module '" .. name .. "' failed to load. Check its pluginNames entry and rebuild.\n" .. tostring(mod))
        end
        return mod
      end
    '';

    luaRcContent =
      safeLuaHelpers
      + "\n"
      + cfg.baseLua
      + "\n"
      + (cfg.extraLuaPlugins or "")
      + "\n"
      + (cfg.extraLuaKeymaps or "")
      + "\n"
      + (cfg.extraLuaAutocmds or "");

    neovim-base = pkgs.wrapNeovimUnstable pkgs.neovim-unwrapped {
      plugins = plugins ++ cfg.plugins;
      inherit luaRcContent;
      neovimRcContent = cfg.extraVim;

      inherit
        (cfg)
        viAlias
        vimAlias
        withNodeJs
        withPython3
        withRuby
        ;
    };

    # Check the shipped bindings before downstream modules reuse any freed keys.
    defaultSnacks = (import ./plugins/navigation/snacks.nix {inherit config;}).flake.nixNvimModules.plugins.navigation.snacks;
    removedAliases = map (key: "<leader>" + key) ["sb" "bb" "pf" "pr"];
    redundantAliases = lib.intersectLists removedAliases (lib.catAttrs "lhs" defaultSnacks.keymaps.nnoremap);

    neovim =
      pkgs.runCommand cfg.packageName
      {
        buildInputs = [pkgs.makeWrapper];
        inherit extraPath;
        passthru = neovim-base.passthru or {};
      }
      ''
        mkdir -p $out
        for x in ${neovim-base}/*; do
          ln -s "$x" "$out/$(basename "$x")"
        done
        rm -rf $out/bin
        mkdir -p $out/bin
        for f in ${neovim-base}/bin/*; do
          name=$(basename "$f")
          if [ "$name" = "nvim" ]; then
            makeWrapper "$f" "$out/bin/nvim" --prefix PATH : "$extraPath"
          else
            ln -s "$f" "$out/bin/$name"
          fi
        done
      '';
  in
    mkIf cfg.enable {
      checks = {
        smoke-test = assert lib.assertMsg (redundantAliases == []) "Redundant Snacks mappings: ${lib.concatStringsSep ", " redundantAliases}";
          pkgs.runCommand "nvim-smoke-test" {buildInputs = [neovim pkgs.git];} ''
            export HOME=$(mktemp -d)
            export NIX_NVIM_SMOKE_PLUGINS=${lib.escapeShellArg (builtins.toJSON cfg.pluginNames)}
            # project.nvim creates its history directory non-recursively.
            nvim --headless --cmd "lua vim.fn.mkdir(vim.fn.stdpath('data'), 'p')" \
              -c "lua dofile('${./smoke-test.lua}')"
            touch $out
          '';
        expert = pkgs.runCommand "nvim-expert-test" {buildInputs = [neovim pkgs.git pkgs.beamPackages.elixir pkgs.beamPackages.erlang];} ''
          export HOME=$(mktemp -d)
          mkdir -p sample/lib
          cd sample
          cat > mix.exs <<'EOF'
          defmodule Sample.MixProject do
            use Mix.Project
            def project, do: [app: :sample, version: "0.1.0"]
          end
          EOF
          cat > lib/sample.ex <<'EOF'
          defmodule Sample do
            @doc "Returns the greeting."
            def greeting, do: :hello
            def run, do: greeting()
          end
          EOF
          # Compile the bundled engine offline before timing definition requests.
          version=${pkgs.beamPackages.expert.version}
          priv=${pkgs.beamPackages.expert}/lib/xp_expert-$version/priv
          cache=$(elixir -e 'IO.puts(:filename.basedir(:user_cache, ~c"expert"))')
          set -o pipefail
          MIX_ENV=prod elixir "$priv/build_engine.exs" \
            --source-path "$priv/engine_source/apps/engine" \
            --vsn "$version" --cache-dir "$cache" | sed "/^engine_meta:/d"

          # A login shell must not replace the devShell toolchain.
          export IN_NIX_SHELL=pure
          export SHELL=${pkgs.runtimeShell}
          # Incompatible editor VM options must not reach Expert.
          ERL_FLAGS='+S invalid' nvim --headless --cmd "lua vim.fn.mkdir(vim.fn.stdpath('data'), 'p')" \
            lib/sample.ex -c "lua dofile('${./expert-test.lua}')"
          touch $out
        '';
        # Diagnostic only: providers may be unavailable in the build sandbox.
        health-check = pkgs.runCommand "nvim-health-check" {buildInputs = [neovim pkgs.git];} ''
          HOME=$(mktemp -d) nvim --headless -c "silent! checkhealth" -c "qa" || true
          touch $out
        '';
        deadnix = pkgs.runCommand "nix-deadnix-check" {buildInputs = [pkgs.deadnix];} ''
          cd ${../../.}
          find ./modules ./lib -type f -name '*.nix' -exec deadnix --fail {} +
          touch $out
        '';
        statix = pkgs.runCommand "nix-statix-check" {buildInputs = [pkgs.statix];} ''
          cd ${../../.}
          statix check ./modules/nixNvim
          touch $out
        '';
        formatting = pkgs.runCommand "nix-format-check" {buildInputs = [pkgs.alejandra];} ''
          cd ${../../.}
          find ./modules ./lib -type f -name '*.nix' -exec alejandra --check {} +
          touch $out
        '';
      };

      packages.${cfg.packageName} = neovim;
      packages.default = neovim;

      apps.default = {
        type = "app";
        program = "${neovim}/bin/nvim";
      };

      apps.${cfg.packageName} = {
        type = "app";
        program = "${neovim}/bin/nvim";
      };

      devShells.default = pkgs.mkShell {
        packages = [neovim] ++ runtimeDeps ++ cfg.extraPackages;
      };
    };
}
