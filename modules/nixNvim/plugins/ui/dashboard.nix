{config, ...}: {
  flake.nixNvimModules.plugins.ui.dashboard = {
    imports = [config.flake.nixNvimModules.plugin];

    inherit (config.flake.nixNvimModules.plugins.navigation.snacks) enable;

    keymaps.nnoremap = [
      {
        lhs = "<leader>h";
        rhsLua = "function() Snacks.dashboard.open() end";
        opts = {desc = "Dashboard";};
      }
    ];

    extraLua = ''
      -- Snacks was initialized by navigation.snacks. UIEnter reads this config.
      Snacks.config.dashboard = {
        enabled = true,
        preset = {
          header = "nix-nvim",
          keys = {
            { key = "f", desc = "Find file", action = function() Snacks.picker.files() end },
            { key = "r", desc = "Recent files", action = function() Snacks.picker.recent() end },
            { key = "g", desc = "Live grep", action = function() Snacks.picker.grep() end },
            { key = "p", desc = "Projects", action = function() Snacks.picker.projects() end },
            { key = "s", desc = "Sessions", enabled = package.loaded.persistence ~= nil,
              action = function() require("persistence").select() end },
            { key = "n", desc = "New file", action = ":enew" },
            { key = "q", desc = "Quit", action = ":qa" },
          },
        },
        sections = {
          { section = "header" },
          { section = "keys", gap = 1, padding = 1 },
          { section = "projects", title = "Recent projects", limit = 5, session = false },
        },
      }
    '';
  };
}
