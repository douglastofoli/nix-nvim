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

    treesitter = pkgsStable.vimPlugins.nvim-treesitter;
    selectedParsers = map (parser: getAttr parser treesitter.builtGrammars) cfg.treesitter.grammars;
    withParsers =
      if cfg.treesitter.withAllGrammars
      then treesitter.withAllGrammars
      else if selectedParsers == []
      then treesitter
      else treesitter.withPlugins (_: selectedParsers);

    # Neovim 0.13 dropped all=false. Request capture lists explicitly and
    # unwrap them in the legacy plugin until we migrate off its configs API.
    compatibleTreesitter = withParsers.overrideAttrs (old: {
      postPatch =
        (old.postPatch or "")
        + ''
          substituteInPlace lua/nvim-treesitter/query_predicates.lua \
            --replace-fail 'all = false' 'all = true' \
            --replace-fail 'local node = match[pred[2]]' 'local node = (match[pred[2]] or {})[1]' \
            --replace-fail 'local node = match[capture_id]' 'local node = (match[capture_id] or {})[1]' \
            --replace-fail 'local node = match[id]' 'local node = (match[id] or {})[1]'
        '';
    });

    plugins =
      map (
        name:
          if name == "nvim-treesitter"
          then compatibleTreesitter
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
            def project, do: [app: :sample, version: "0.1.0", elixir: "~> 1.20.0"]
          end
          EOF
          cat > lib/sample.ex <<'EOF'
          defmodule Sample do
            @doc "Returns the greeting."
            def greeting, do: :hello
            def run, do: greeting()
          end
          EOF
          # Expert decodes a base64 runtime probe with stderr merged into stdout.
          # Elixir's Latin-1 warning corrupts that response in the build sandbox.
          export LC_ALL=${
            if pkgs.stdenv.isDarwin
            then "en_US.UTF-8"
            else "C.UTF-8"
          }

          # A login shell must not replace the devShell toolchain.
          export IN_NIX_SHELL=pure
          export SHELL=${pkgs.runtimeShell}
          # Nix Mix still works when the engine would pick broken shims.
          mkdir "$HOME/shims"
          for tool in elixir erl; do
            printf '#!%s\nexit 126\n' "${pkgs.runtimeShell}" > "$HOME/shims/$tool"
            chmod +x "$HOME/shims/$tool"
          done
          export PATH="$HOME/shims:$PATH"
          mix format --check-formatted lib/sample.ex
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
