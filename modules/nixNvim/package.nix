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
        # Diagnostic only: providers may be unavailable in the build sandbox.
        health-check = pkgs.runCommand "nvim-health-check" {buildInputs = [neovim];} ''
          HOME=$(mktemp -d) nvim --headless -c "silent! checkhealth" -c "qa" || true
          touch $out
        '';
        nix-quality = pkgs.runCommand "nix-quality-check" {buildInputs = [pkgs.deadnix pkgs.statix];} ''
          cd ${../../.}
          deadnix --fail \
            ./lib/plugins.nix \
            ./modules/nixNvim/options.nix \
            ./modules/nixNvim/plugins-aggregate.nix \
            ./modules/nixNvim/keymaps.nix \
            ./modules/nixNvim/plugins/lsp/lsp.nix \
            ./modules/nixNvim/plugins/navigation/telescope.nix \
            ./modules/nixNvim/plugins/navigation/which-key.nix \
            ./modules/nixNvim/plugins/debug/dap.nix \
            ./modules/nixNvim/package.nix
          statix check ./modules/nixNvim
          touch $out
        '';
        deadnix = pkgs.runCommand "nix-deadnix-check" {buildInputs = [pkgs.deadnix];} ''
          cd ${../../.}
          deadnix --fail \
            ./lib/plugins.nix \
            ./modules/nixNvim/options.nix \
            ./modules/nixNvim/plugins-aggregate.nix \
            ./modules/nixNvim/keymaps.nix \
            ./modules/nixNvim/plugins/lsp/lsp.nix \
            ./modules/nixNvim/plugins/navigation/telescope.nix \
            ./modules/nixNvim/plugins/navigation/which-key.nix \
            ./modules/nixNvim/plugins/debug/dap.nix \
            ./modules/nixNvim/package.nix
          touch $out
        '';
        statix = pkgs.runCommand "nix-statix-check" {buildInputs = [pkgs.statix];} ''
          cd ${../../.}
          statix check ./modules/nixNvim
          touch $out
        '';
        formatting = pkgs.runCommand "nix-format-check" {buildInputs = [pkgs.alejandra];} ''
          cd ${../../.}
          alejandra --check \
            ./lib/plugins.nix \
            ./modules/nixNvim/options.nix \
            ./modules/nixNvim/plugins-aggregate.nix \
            ./modules/nixNvim/keymaps.nix \
            ./modules/nixNvim/plugins/lsp/lsp.nix \
            ./modules/nixNvim/plugins/navigation/telescope.nix \
            ./modules/nixNvim/plugins/navigation/which-key.nix \
            ./modules/nixNvim/plugins/debug/dap.nix \
            ./modules/nixNvim/package.nix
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
