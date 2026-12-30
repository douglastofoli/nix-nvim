{config, ...}: {
  flake.nixNvimModules.plugins.navigation.project = {
    imports = [config.flake.nixNvimModules.plugin];

    enable = true;

    pluginNames = ["project-nvim"];

    # nixpkgs uses DrKJeff16/project.nvim (module is "project", not "project_nvim")
    extraLua = ''
      vim.fn.mkdir(vim.fn.stdpath("data"), "p")
      require("project").setup({
        -- Version control markers only: project.nvim picks the nearest directory
        -- with any marker, so nested app files would move out of the repository.
        patterns = { ".git", "_darcs", ".hg", ".bzr", ".svn" },
        lsp = { enabled = true, use_pattern_matching = true },
      })
    '';
  };
}
