{config, ...}: {
  flake.nixNvimModules.plugins.misc.persistence = {
    imports = [config.flake.nixNvimModules.plugin];

    enable = true;
    pluginNames = ["persistence-nvim"];

    extraLua = ''
      do
        local session = require("persistence")
        local stdin = false
        -- A saved terminal keeps only its program name, so restoring a Mix split
        -- would run the default task.
        vim.opt.sessionoptions:remove("terminal")
        vim.api.nvim_create_autocmd("StdinReadPre", {
          once = true,
          callback = function() stdin = true end,
        })
        -- Register before Snacks handles UIEnter so restored files take precedence.
        vim.api.nvim_create_autocmd("UIEnter", {
          once = true,
          nested = true,
          callback = function()
            session.setup({ need = 1, branch = false })
            if not stdin and vim.fn.argc(-1) == 0 and vim.v.this_session == ""
              and vim.api.nvim_buf_get_name(0) == "" and vim.bo.buftype == ""
              and not vim.bo.modified and vim.api.nvim_buf_line_count(0) == 1
              and vim.api.nvim_get_current_line() == "" then
              session.load()
            end
          end,
        })
      end
    '';

    keymaps = {
      whichKeyGroups = [
        {
          prefix = "<leader>S";
          group = "sessions";
        }
      ];
      nnoremap = [
        {
          lhs = "<leader>Ss";
          rhsLua = "function() require('persistence').save() end";
          opts = {desc = "Save session";};
        }
        {
          lhs = "<leader>Sr";
          rhsLua = "function() require('persistence').load() end";
          opts = {desc = "Restore session";};
        }
        {
          lhs = "<leader>Sl";
          rhsLua = "function() require('persistence').select() end";
          opts = {desc = "Select session";};
        }
        {
          lhs = "<leader>Sd";
          rhsLua = "function() require('persistence').stop() end";
          opts = {desc = "Skip session save on exit";};
        }
      ];
    };
  };
}
