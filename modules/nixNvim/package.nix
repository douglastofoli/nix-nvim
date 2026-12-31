{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf getAttr;
  pluginsLib = import ../../lib/plugins.nix {inherit lib;};
in {
  perSystem = {pkgs, ...}: let
    cfg = config.flake.nixNvim;
    # Same nixpkgs revision as Neovim so parsers and queries match the editor ABI.
    treesitter = pkgs.vimPlugins.nvim-treesitter;
    selectedParsers = map (parser: getAttr parser treesitter.builtGrammars) cfg.treesitter.grammars;
    withParsers =
      if cfg.treesitter.withAllGrammars
      then treesitter.withAllGrammars
      else if selectedParsers == []
      then treesitter
      else treesitter.withPlugins (_: selectedParsers);

    plugins =
      map (
        name:
          if name == "nvim-treesitter"
          then withParsers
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
      -- A failing plugin must not stop the rest of init. The checks read failures.
      _G.NixNvim.failures = {}
      function _G.NixNvim.load_plugin(name, setup)
        local ok, err = pcall(setup)
        if not ok then
          local message = "nix-nvim: plugin '" .. name .. "' failed to load: " .. tostring(err)
          table.insert(_G.NixNvim.failures, message)
          vim.schedule(function()
            vim.notify(message, vim.log.levels.ERROR)
          end)
        end
      end
    '';

    # The checks also use this to build an editor with their own plugin Lua.
    mkNeovim = pluginLua: let
      neovim-base = pkgs.wrapNeovimUnstable pkgs.neovim-unwrapped {
        plugins = plugins ++ cfg.plugins;
        luaRcContent =
          safeLuaHelpers
          + "\n"
          + cfg.baseLua
          + "\n"
          + pluginLua
          + "\n"
          + (cfg.extraLuaKeymaps or "")
          + "\n"
          + (cfg.extraLuaAutocmds or "");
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
    in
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
          case "$name" in
            nvim) makeWrapper "$f" "$out/bin/nvim" --prefix PATH : "$extraPath" ;;
            # The aliases must go through the wrapper above to get extraPath.
            vi | vim) ln -s nvim "$out/bin/$name" ;;
            *) ln -s "$f" "$out/bin/$name" ;;
          esac
        done
      '';
    neovim = mkNeovim (cfg.extraLuaPlugins or "");

    # One snippet declares a local, one raises, and one runs after every real
    # plugin. Built like real plugin modules, so their names come from the tree.
    testPlugins = tree: pluginsLib.pluginsLua (pluginsLib.enabledPlugins {test = tree;});
    brokenNeovim = mkNeovim (lib.concatStringsSep "\n" [
      (testPlugins {
        declares.extraLua = "local leaked = true";
        fails.extraLua = ''
          error("forced failure")
        '';
      })
      (cfg.extraLuaPlugins or "")
      (testPlugins {after.extraLua = "_G.after_failure = { leaked = leaked }";})
    ]);

    # Check the shipped bindings before downstream modules reuse any freed keys.
    defaultSnacks = (import ./plugins/navigation/snacks.nix {inherit config;}).flake.nixNvimModules.plugins.navigation.snacks;
    defaultWhichKey = (import ./plugins/navigation/which-key.nix {inherit config;}).flake.nixNvimModules.plugins.navigation.which-key;
    removedAliases = map (key: "<leader>" + key) ["sb" "bb" "pf" "pr" "ge"];
    redundantAliases = lib.intersectLists removedAliases (lib.catAttrs "lhs" (defaultSnacks.keymaps.nnoremap ++ defaultWhichKey.keymaps.nnoremap));
  in
    mkIf cfg.enable {
      checks = {
        smoke-test = assert lib.assertMsg (redundantAliases == []) "Redundant default mappings: ${lib.concatStringsSep ", " redundantAliases}";
          pkgs.runCommand "nvim-smoke-test" {buildInputs = [neovim pkgs.git];} ''
            export NIX_NVIM_SMOKE_PLUGINS=${lib.escapeShellArg (builtins.toJSON cfg.pluginNames)}
            for editor in nvim ${lib.optionalString cfg.viAlias "vi"} ${lib.optionalString cfg.vimAlias "vim"}; do
              echo "smoke test: $editor"
              export HOME=$(mktemp -d)
              # project.nvim creates its history directory non-recursively.
              "${neovim}/bin/$editor" --headless --cmd "lua vim.fn.mkdir(vim.fn.stdpath('data'), 'p')" \
                -c "lua dofile('${./smoke-test.lua}')"
            done
            touch $out
          '';
        plugin-isolation = pkgs.runCommand "nvim-plugin-isolation-test" {buildInputs = [pkgs.git];} ''
          export NIX_NVIM_SMOKE_PLUGINS=${lib.escapeShellArg (builtins.toJSON cfg.pluginNames)}
          export HOME=$(mktemp -d)
          "${brokenNeovim}/bin/nvim" --headless --cmd "lua vim.fn.mkdir(vim.fn.stdpath('data'), 'p')" \
            -c "lua dofile('${./isolation-test.lua}')"

          # The smoke test must not pass with a plugin that failed.
          export HOME=$(mktemp -d)
          if "${brokenNeovim}/bin/nvim" --headless --cmd "lua vim.fn.mkdir(vim.fn.stdpath('data'), 'p')" \
            -c "lua dofile('${./smoke-test.lua}')" > smoke.log 2>&1; then
            echo "smoke test passed despite a plugin failure"
            exit 1
          fi
          cat smoke.log
          grep -F "plugin 'test.fails' failed to load" smoke.log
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
        mix = pkgs.runCommand "nvim-mix-test" {buildInputs = [neovim pkgs.git pkgs.beamPackages.elixir pkgs.beamPackages.erlang];} ''
          export HOME=$(mktemp -d)
          export LC_ALL=${
            if pkgs.stdenv.isDarwin
            then "en_US.UTF-8"
            else "C.UTF-8"
          }
          mkdir -p "sample project/test"
          cat > "sample project/mix.exs" <<'EOF'
          defmodule Sample.MixProject do
            use Mix.Project
            def project, do: [app: :sample, version: "0.1.0", elixir: "~> 1.20", aliases: ["sample.hello": &hello/1]]
            # Enough output to scroll the terminal.
            defp hello(_), do: Enum.each(1..100, &IO.puts("hello #{&1}"))
          end
          EOF
          echo "ExUnit.start(exclude: [:fails])" > "sample project/test/test_helper.exs"
          # The first test holds mix until the editor creates the "gate" file.
          cat > "sample project/test/sample_test.exs" <<'EOF'
          defmodule SampleTest do
            use ExUnit.Case

            test "first" do
              File.write!("ran_first", "")
              wait_for_gate()
              IO.puts("gate opened")
            end

            test "second" do
              File.write!("ran_second", "")
            end

            # Only runs when asked for by line. Fails once "gate_fail" exists.
            @tag :fails
            test "third" do
              wait_for_gate("gate_fail")
              flunk("boom")
            end

            defp wait_for_gate(gate \\ "gate") do
              unless File.exists?(gate) do
                Process.sleep(50)
                wait_for_gate(gate)
              end
            end
          end
          EOF
          nvim --headless --cmd "lua vim.fn.mkdir(vim.fn.stdpath('data'), 'p')" \
            -c "lua dofile('${./mix-test.lua}')"
          touch $out
        '';
        project = pkgs.runCommand "nvim-project-test" {buildInputs = [neovim pkgs.git];} ''
          export HOME=$(mktemp -d)
          nvim --headless --cmd "lua vim.fn.mkdir(vim.fn.stdpath('data'), 'p')" \
            -c "lua dofile('${./project-test.lua}')"
          touch $out
        '';
        tailwind = pkgs.runCommand "nvim-tailwind-test" {buildInputs = [neovim pkgs.git pkgs.beamPackages.elixir pkgs.beamPackages.erlang];} ''
          export HOME=$(mktemp -d)
          export LC_ALL=${
            if pkgs.stdenv.isDarwin
            then "en_US.UTF-8"
            else "C.UTF-8"
          }
          export SHELL_PATH=${pkgs.runtimeShell}
          export TAILWIND_LSP=${pkgs.tailwindcss-language-server}/bin/tailwindcss-language-server
          # A server installed by the user must not replace the one from the flake.
          mkdir "$HOME/shims"
          printf '#!%s\ntouch "%s/shim-ran"\nexit 1\n' "$SHELL_PATH" "$HOME" > "$HOME/shims/tailwindcss-language-server"
          chmod +x "$HOME/shims/tailwindcss-language-server"
          export PATH="$HOME/shims:$PATH"
          nvim --headless --cmd "lua vim.fn.mkdir(vim.fn.stdpath('data'), 'p')" \
            -c "lua dofile('${./tailwind-test.lua}')"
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
