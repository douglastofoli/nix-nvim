local function check_pickers()
  local launch = vim.fn.getcwd()
  local current = vim.fn.tempname()
  local root = vim.fn.tempname()
  vim.fn.mkdir(current, "p")
  vim.fn.mkdir(root, "p")
  vim.api.nvim_buf_set_name(0, root .. "/example.txt")
  vim.api.nvim_set_current_dir(current)

  local picker, project = Snacks.picker, package.loaded.project
  local detected = root
  package.loaded.project = { get_project_root = function() return detected end }
  local calls
  Snacks.picker = {}
  for _, name in ipairs({ "buffers", "files", "recent" }) do
    Snacks.picker[name] = function(opts)
      table.insert(calls, { name, (opts and opts.cwd) or vim.fn.getcwd() })
    end
  end

  local function check(key, name, cwd)
    local map = vim.fn.maparg(vim.g.mapleader .. key, "n", false, true)
    assert(type(map.callback) == "function", "Missing picker mapping: " .. key)
    calls = {}
    map.callback()
    assert(vim.deep_equal(calls, { { name, cwd } }), key .. ": unexpected picker calls " .. vim.inspect(calls))
  end

  check("bl", "buffers", current)
  check("sf", "files", current)
  check("fr", "recent", current)
  check("ff", "files", root)
  detected = nil
  check("ff", "files", launch)

  Snacks.picker, package.loaded.project = picker, project
  vim.api.nvim_set_current_dir(launch)
end

local function check_diagnostic_jumps()
  local jump, open_float = vim.diagnostic.jump, vim.diagnostic.open_float
  local buf = vim.api.nvim_get_current_buf()
  for key, count in pairs({ ["[d"] = -1, ["]d"] = 1 }) do
    local options, float
    vim.diagnostic.jump = function(opts) options = opts end
    vim.diagnostic.open_float = function(opts) float = opts end
    vim.fn.maparg(key, "n", false, true).callback()
    assert(options and options.count == count, key .. ": wrong diagnostic direction")
    options.on_jump({}, buf)
    assert(vim.deep_equal(float, { bufnr = buf, scope = "cursor", focus = false }), key .. ": unexpected float")
  end
  vim.diagnostic.jump, vim.diagnostic.open_float = jump, open_float
end

local function check_completion_docs()
  local buf = vim.api.nvim_create_buf(false, true)
  require("blink.cmp.lib.window.docs").render_detail_and_documentation({
    bufnr = buf,
    documentation = { kind = "markdown", value = "Example\n\n```lua\nprint(42)\n```" },
    max_width = 40,
    use_treesitter_highlighting = true,
  })
  local parser = assert(vim.treesitter.get_parser(buf, "markdown"))
  assert(parser:children().lua, "Missing Lua injection in completion documentation")
  vim.api.nvim_buf_delete(buf, { force = true })
end

local function uses_treesitter_indent()
  return vim.bo.indentexpr:find("nvim%-treesitter") ~= nil
end

local function check_treesitter()
  assert(package.loaded["nvim-treesitter"], "nvim-treesitter was not initialized")
  assert(package.loaded["nvim-treesitter.configs"] == nil, "legacy nvim-treesitter.configs should not load")
  assert(vim.treesitter.query.get("lua", "indents"), "Expected Lua indents query")
  assert(vim.treesitter.query.get("vim", "indents") == nil, "Vim should not ship an indents query")

  vim.cmd("enew!")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "local answer = 42" })
  vim.bo.filetype = "lua"

  local buf = vim.api.nvim_get_current_buf()
  local parser = assert(vim.treesitter.get_parser(buf, "lua"), "Missing Lua Tree-sitter parser")
  parser:parse()
  assert(vim.treesitter.highlighter.active[buf], "Tree-sitter highlighting did not start for Lua")
  assert(uses_treesitter_indent(), "Tree-sitter indentexpr was not set for Lua")

  vim.cmd("enew!")
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "function Foo()", "  echo 1", "endfunction" })
  vim.bo.filetype = "vim"
  buf = vim.api.nvim_get_current_buf()
  parser = assert(vim.treesitter.get_parser(buf, "vim"), "Missing Vim Tree-sitter parser")
  parser:parse()
  assert(vim.treesitter.highlighter.active[buf], "Tree-sitter highlighting did not start for Vim")
  assert(not uses_treesitter_indent(), "Vim has no indents query; Tree-sitter indentexpr must stay unset")

  vim.bo.filetype = "lua"
  assert(uses_treesitter_indent(), "Tree-sitter indentexpr was not restored for Lua")
  vim.bo.filetype = "vim"
  assert(not uses_treesitter_indent(), "Switching from Lua to Vim left a stale Tree-sitter indentexpr")
end

local function check_commenting()
  -- Native gc reads the language at the cursor, so parse as a redraw would.
  local function press(lnum, keys)
    local parser = vim.treesitter.get_parser(0, nil, { error = false })
    if parser then
      parser:parse(true)
    end
    vim.api.nvim_win_set_cursor(0, { lnum, #vim.fn.getline(lnum):match("^%s*") })
    vim.cmd("normal " .. keys)
  end

  local function buffer()
    return vim.api.nvim_buf_get_lines(0, 0, -1, false)
  end

  local function open(ft, lines)
    vim.cmd("enew!")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.bo.filetype = ft
  end

  local function check(ft, lines, lnum, keys, commented)
    open(ft, lines)
    for _, expected in ipairs({ commented, lines }) do
      press(lnum, keys)
      assert(vim.deep_equal(buffer(), expected), ft .. " " .. keys .. ": got " .. vim.inspect(buffer()))
    end
  end

  -- For lines whose comment changes how Tree-sitter reads them.
  local function restores(ft, lines, lnum)
    for _, keys in ipairs({ "gcc", "Vgc", "Vkgc" }) do
      open(ft, lines)
      press(lnum, keys)
      assert(not vim.deep_equal(buffer(), lines), ft .. " " .. keys .. ": nothing was commented")
      press(keys == "Vkgc" and lnum or vim.fn.line("."), keys)
      assert(vim.deep_equal(buffer(), lines), ft .. " " .. keys .. ": got " .. vim.inspect(buffer()))
    end
  end

  local function parsers(...)
    for _, lang in ipairs({ ... }) do
      if not vim.treesitter.language.add(lang) then
        return false
      end
    end
    return true
  end

  for ft, case in pairs({
    elixir = { { "x = 1", "y = 2" }, { "# x = 1", "# y = 2" } },
    heex = { { "<p>a</p>", "<p>b</p>" }, { "<%!-- <p>a</p> --%>", "<%!-- <p>b</p> --%>" } },
    nix = { { "a = 1;", "b = 2;" }, { "# a = 1;", "# b = 2;" } },
  }) do
    local lines, commented = case[1], case[2]
    check(ft, lines, 1, "gcc", { commented[1], lines[2] })
    check(ft, lines, 1, "Vjgc", commented)
  end

  -- Injected languages need their parsers, which downstream flakes may omit.
  if parsers("elixir", "markdown") then
    local module = {
      "defmodule A do", '  @moduledoc """', "  ## Examples", '  """', "", '  @doc """', "  Hi", '  """', "end",
    }
    restores("elixir", module, 4)
    restores("elixir", { '@doc """', "Hi", '"""', "def f, do: 1" }, 3)
    -- A Markdown heading looks like an Elixir comment, but must still be commented.
    local commented = vim.deepcopy(module)
    commented[3] = "  <!-- ## Examples -->"
    check("elixir", module, 3, "gcc", commented)
  end

  if parsers("heex", "elixir") then
    restores("heex", { "<.foo bar={", "  @y", "} />" }, 3)
    restores("elixir", { "def f(assigns) do", '  ~H"""', "  <.foo bar={", "    @y", "  } />", '  """', "end" }, 5)
  end

  if parsers("nix", "lua") then
    restores("nix", { "{", "  c = /* lua */ ''", "    local x = 1", "  '';", "}" }, 4)
    restores("nix", { "{", "  c = # lua", "  ''", "    local x = 1", "  '';", "}" }, 5)
  end

  if parsers("nix", "vim") then
    restores("nix", { "{", "  c = /* vim */ ''", "    set number", "  '';", "}" }, 4)
  end

  if parsers("elixir", "heex") then
    local lines = { "def render(assigns) do", '  ~H"""', "  <p>a</p>", "  <p>b</p>", '  """', "end" }
    local commented = vim.deepcopy(lines)
    commented[3], commented[4] = "  <%!-- <p>a</p> --%>", "  <%!-- <p>b</p> --%>"
    check("elixir", lines, 3, "gcc", { lines[1], lines[2], commented[3], lines[4], lines[5], lines[6] })
    check("elixir", lines, 3, "Vjgc", commented)
  end
end

local ok, err = xpcall(function()
  assert(vim.v.errmsg == "", vim.v.errmsg)
  -- Only check enabled components: downstream flakes may disable plugins.
  local modules = {
    ["snacks-nvim"] = "snacks",
    ["persistence-nvim"] = "persistence",
    ["telescope-nvim"] = "telescope",
    ["nvim-dap"] = "dap",
    ["nvim-dap-ui"] = "dapui",
    ["nvim-treesitter"] = "nvim-treesitter",
    ["nvim-cmp"] = "cmp",
  }
  local plugins = vim.json.decode(vim.env.NIX_NVIM_SMOKE_PLUGINS)
  if vim.tbl_contains(plugins, "blink-cmp") and vim.tbl_contains(plugins, "nvim-treesitter") then
    check_completion_docs()
  end
  if vim.tbl_contains(plugins, "nvim-treesitter") then
    check_treesitter()
  end
  check_commenting()
  for _, plugin in ipairs(plugins) do
    if plugin == "nvim-lspconfig" then
      check_diagnostic_jumps()
    end
    if plugin == "conform-nvim" then
      local formatters = require("conform").formatters_by_ft.nix
      assert(vim.deep_equal(formatters, { "alejandra" }), "Nix formatting must match CI")
      assert(vim.fn.executable("alejandra") == 1, "Alejandra is missing from PATH")
    end
    local module = modules[plugin]
    if module then
      assert(package.loaded[module], module .. " was not initialized")
    end
    if plugin == "snacks-nvim" then
      check_pickers()
    end
  end
  if vim.tbl_contains(plugins, "neotest")
    and vim.tbl_contains(plugins, "elixir-tools-nvim")
    and vim.tbl_contains(plugins, "which-key-nvim")
  then
    local expected = { mn = "Neotest", mf = "Neotest", mt = "Mix", mT = "Mix", mc = "Mix", mx = "Mix" }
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
