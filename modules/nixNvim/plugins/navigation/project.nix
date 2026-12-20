{ config, ... }:
{
  flake.nixNvimModules.plugins.navigation.project = {
    imports = [ config.flake.nixNvimModules.plugin ];

    enable = true;

    pluginNames = [ "project-nvim" ];

    # nixpkgs uses DrKJeff16/project.nvim (module is "project", not "project_nvim")
    extraLua = ''
      vim.fn.mkdir(vim.fn.stdpath("data"), "p")
      require("project").setup({
        patterns = { ".git", "_darcs", ".hg", ".bzr", ".svn", "Makefile", "package.json", "mix.exs" },
        lsp = { enabled = true, use_pattern_matching = true },
      })
    '';
  };
}
