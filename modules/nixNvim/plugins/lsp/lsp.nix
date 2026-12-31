{
  config,
  lib,
  ...
}: let
  servers = {
    lua_ls = {
      packageName = "lua-language-server";
      cmd = [
        "lua-language-server"
      ];
      filetypes = ["lua"];
      rootMarkers = [
        ".luarc.json"
        ".luarc.jsonc"
        ".git"
      ];
    };
    nil_ls = {
      packageName = "nil";
      cmd = ["nil"];
      filetypes = ["nix"];
      rootMarkers = [
        "flake.nix"
        ".git"
      ];
    };
    expert = {
      packageName = "beamPackages.expert";
      # The Nix eval wrapper skips upstream start_expert's VM flag cleanup.
      cmdEnv = {
        ELIXIR_ERL_OPTIONS = "";
        ERL_AFLAGS = "";
        ERL_FLAGS = "";
        ERL_ZFLAGS = "";
        # Expert 0.2.6 otherwise asks a login shell to rebuild the devShell PATH.
        SHELL = lib.mkLuaInline ''(vim.env.IN_NIX_SHELL or expertPath) and "" or nil'';
        PATH = lib.mkLuaInline "expertPath";
      };
      cmd = [
        "expert"
        "--stdio"
      ];
      filetypes = [
        "elixir"
        "eelixir"
        "heex"
      ];
      rootMarkers = [
        "mix.exs"
        ".git"
      ];
    };
    # filetypes, settings and before_init come from nvim-lspconfig.
    tailwindcss = {
      packageName = "tailwindcss-language-server";
      # A table, so the copy in a project's node_modules is never preferred.
      cmd = [
        "tailwindcss-language-server"
        "--stdio"
      ];
      rootDirLua = ''dofile("${./tailwind-root.lua}")'';
    };
  };

  mkLuaList = values: "{ " + lib.concatStringsSep ", " (map (v: "\"${v}\"") values) + " }";

  mkServerConfigLua = name: server: ''
    vim.lsp.config("${name}", {
      cmd = ${mkLuaList server.cmd},
      ${lib.optionalString (server ? cmdEnv) "cmd_env = ${lib.generators.toLua {} server.cmdEnv},"}
      ${lib.optionalString (server ? filetypes) "filetypes = ${mkLuaList server.filetypes},"}
      ${lib.optionalString (server ? rootMarkers) "root_markers = ${mkLuaList server.rootMarkers},"}
      ${lib.optionalString (server ? rootDirLua) "root_dir = ${server.rootDirLua},"}
    })
  '';

  diagnosticJump = count: ''
    function()
      vim.diagnostic.jump({
        count = ${toString count},
        on_jump = function(_, bufnr)
          vim.diagnostic.open_float({ bufnr = bufnr, scope = "cursor", focus = false })
        end,
      })
    end
  '';

  serverNames = builtins.attrNames servers;
  managedPackages = lib.filter (p: p != null) (map (name: servers.${name}.packageName) serverNames);
  lspConfigLua = lib.concatStringsSep "\n\n" (map (name: mkServerConfigLua name servers.${name}) serverNames);
  lspEnableLua = lib.concatStringsSep "\n" (map (name: ''vim.lsp.enable("${name}")'') serverNames);
in {
  flake.nixNvimModules.plugins.lsp.lsp = {
    imports = [config.flake.nixNvimModules.plugin];

    enable = true;

    pluginNames = [
      "nvim-lspconfig"
    ];

    extraPackageNames = managedPackages;

    extraLua = ''
      -- Nix Mix can run via its absolute shebang even when shims shadow
      -- elixir and erl. Expert probes both commands separately by name.
      local function expertRuntimePath()
        local path = vim.env.PATH or ""
        local mix = vim.fn.exepath("mix")
        local store = "${builtins.storeDir}/"
        if not vim.env.IN_NIX_SHELL and not vim.startswith(mix, store) then
          return nil
        end

        local elixir, erl
        for dir in path:gmatch("[^:]+") do
          if vim.startswith(dir, store) then
            if not elixir and vim.fn.executable(dir .. "/mix") == 1
                and vim.fn.executable(dir .. "/elixir") == 1 then
              elixir = dir
            end
            if not erl and vim.fn.executable(dir .. "/erl") == 1 then
              erl = dir
            end
            if elixir and erl then
              return table.concat({ elixir, erl, path }, ":")
            end
          end
        end
      end
      local expertPath = expertRuntimePath()

      ${lspConfigLua}

      ${lspEnableLua}
    '';

    keymaps = {
      nnoremap = [
        {
          lhs = "gd";
          rhsLua = "vim.lsp.buf.definition";
          opts = {desc = "Definition";};
        }
        {
          lhs = "gD";
          rhsLua = "vim.lsp.buf.declaration";
          opts = {desc = "Declaration";};
        }
        {
          lhs = "gi";
          rhsLua = "vim.lsp.buf.implementation";
          opts = {desc = "Implementation";};
        }
        {
          lhs = "K";
          rhsLua = "vim.lsp.buf.hover";
          opts = {desc = "Hover docs";};
        }
        {
          lhs = "[d";
          rhsLua = diagnosticJump (-1);
          opts = {desc = "Prev diagnostic";};
        }
        {
          lhs = "]d";
          rhsLua = diagnosticJump 1;
          opts = {desc = "Next diagnostic";};
        }
      ];
    };
  };
}
