{config, ...}: {
  flake.nixNvimModules.plugins.language.treesitter = {
    imports = [config.flake.nixNvimModules.plugin];

    enable = true;

    # Special: nvim-treesitter uses withAllGrammars in package.nix
    pluginNames = [
      "nvim-treesitter"
      "nvim-treesitter-context"
    ];

    extraLua = ''
      -- nvim-treesitter main no longer exposes configs.setup. Highlighting is
      -- started by Neovim; indentation still comes from the plugin.
      require("nvim-treesitter")

      local function start_treesitter(bufnr)
        if not vim.api.nvim_buf_is_valid(bufnr) or not vim.api.nvim_buf_is_loaded(bufnr) then
          return
        end

        local ft = vim.bo[bufnr].filetype
        if ft == "" then
          return
        end

        local lang = vim.treesitter.language.get_lang(ft)
        if not lang then
          return
        end

        if pcall(vim.treesitter.start, bufnr, lang) then
          vim.bo[bufnr].indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
        end
      end

      vim.api.nvim_create_autocmd("FileType", {
        group = vim.api.nvim_create_augroup("nix_nvim_treesitter", { clear = true }),
        callback = function(args)
          start_treesitter(args.buf)
        end,
      })

      for _, bufnr in ipairs(vim.api.nvim_list_bufs()) do
        start_treesitter(bufnr)
      end

      require("treesitter-context").setup({
        enable = true,
        throttle = true,
        max_lines = 0,
      })
    '';
  };

  flake.nixNvim.treesitter = {
    withAllGrammars = false;
    grammars = [
      "bash"
      "css"
      "dockerfile"
      "elixir"
      "eex"
      "heex"
      "html"
      "javascript"
      "json"
      "lua"
      "markdown"
      "markdown_inline"
      "nix"
      "python"
      "query"
      "regex"
      "toml"
      "tsx"
      "typescript"
      "vim"
      "vimdoc"
      "yaml"
    ];
  };
}
