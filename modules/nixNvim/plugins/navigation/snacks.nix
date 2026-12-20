{config, ...}: let
  pick = keys: source: desc: {
    lhs = "<leader>${keys}";
    rhsLua = "function() Snacks.picker.${source}() end";
    opts = {inherit desc;};
  };
in {
  flake.nixNvimModules.plugins.navigation.snacks = {
    imports = [config.flake.nixNvimModules.plugin];

    enable = true;
    pluginNames = ["snacks-nvim"];
    extraPackageNames = ["fd" "ripgrep"];

    extraLua = ''
      require("snacks").setup({
        picker = { enabled = true },
      })
    '';

    keymaps.nnoremap = [
      {
        lhs = "<leader>ff";
        rhsLua = ''
          (function()
            local launch_dir = vim.fn.getcwd()
            return function()
              local root
              if vim.api.nvim_buf_get_name(0) ~= "" then
                local project = package.loaded.project
                root = project and project.get_project_root()
              end
              Snacks.picker.files({ cwd = root or launch_dir })
            end
          end)()
        '';
        opts = {desc = "Find file in project";};
      }
      (pick "fr" "recent" "Recent files")
      (pick "sf" "files" "Find files")
      (pick "sg" "grep" "Live grep")
      (pick "sw" "grep_word" "Grep word under cursor")
      (pick "sb" "buffers" "Buffers")
      (pick "sh" "help" "Help tags")
      (pick "sr" "resume" "Resume last search")
      (pick "bl" "buffers" "List buffers")
      (pick "bb" "buffers" "Buffers")
      (pick "pf" "files" "Find in cwd")
      (pick "pr" "recent" "Recent files")
      (pick "pp" "projects" "Recent projects")
    ];
  };
}
