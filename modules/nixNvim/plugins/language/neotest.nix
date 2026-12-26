{ config, ... }:
{
  flake.nixNvimModules.plugins.language.neotest = {
    imports = [ config.flake.nixNvimModules.plugin ];

    enable = true;

    pluginNames = [
      "neotest"
      "neotest-elixir"
    ];

    extraLua = ''
      require("neotest").setup({
        adapters = {
          require("neotest-elixir"),
        },
        output = { open_on_run = true },
        summary = { animated = true },
      })
    '';

    keymaps = {
      nnoremap = [
        {
          lhs = "<leader>mn";
          rhsLua = "function() require('neotest').run.run() end";
          opts = {
            desc = "Neotest: run nearest test";
          };
        }
        {
          lhs = "<leader>mf";
          rhsLua = "function() require('neotest').run.run(vim.fn.expand('%')) end";
          opts = {
            desc = "Neotest: run file tests";
          };
        }
        {
          lhs = "<leader>ms";
          rhsLua = "function() require('neotest').summary.toggle() end";
          opts = {
            desc = "Test summary";
          };
        }
        {
          lhs = "<leader>mo";
          rhsLua = "function() require('neotest').output_panel.toggle() end";
          opts = {
            desc = "Test output";
          };
        }
      ];
    };
  };
}
