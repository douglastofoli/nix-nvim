local ok, err = xpcall(function()
  assert(vim.v.errmsg == "", vim.v.errmsg)
  -- Only check enabled components: downstream flakes may disable plugins.
  local modules = {
    ["snacks-nvim"] = "snacks",
    ["persistence-nvim"] = "persistence",
    ["telescope-nvim"] = "telescope",
    ["nvim-dap"] = "dap",
    ["nvim-dap-ui"] = "dapui",
    ["nvim-treesitter"] = "nvim-treesitter.configs",
    ["nvim-cmp"] = "cmp",
  }
  local plugins = vim.json.decode(vim.env.NIX_NVIM_SMOKE_PLUGINS)
  for _, plugin in ipairs(plugins) do
    local module = modules[plugin]
    if module then
      assert(package.loaded[module], module .. " was not initialized")
    end
  end
  if vim.tbl_contains(plugins, "neotest")
    and vim.tbl_contains(plugins, "elixir-tools-nvim")
    and vim.tbl_contains(plugins, "which-key-nvim")
  then
    local expected = { mn = "Neotest", mf = "Neotest", mt = "Mix", mT = "Mix" }
    for _, ft in ipairs({ "elixir", "eelixir", "heex" }) do
      vim.cmd("enew!")
      vim.bo.filetype = ft
      for key, runner in pairs(expected) do
        local map = vim.fn.maparg(vim.g.mapleader .. key, "n", false, true)
        assert(vim.startswith(map.desc or "", runner), ft .. ": expected " .. runner .. " on " .. key)
      end
    end
  end
  assert(type(vim.lsp.config) == "table", "Neovim 0.11 LSP API required")
end, debug.traceback)
if not ok then
  io.stderr:write(err .. "\n")
  vim.cmd("cquit 1")
else
  vim.cmd("qa!")
end
