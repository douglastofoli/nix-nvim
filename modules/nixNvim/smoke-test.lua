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
  for _, name in ipairs({ "buffers", "files", "git_status", "recent" }) do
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
  check("gs", "git_status", current)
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

local function check_lsp_servers()
  local configs = vim.lsp.get_configs({ enabled = true })
  assert(#configs > 0, "No LSP server was enabled")
  for _, config in ipairs(configs) do
    -- A cmd can also be a function, which names no executable to check.
    if type(config.cmd) == "table" then
      local message = ("LSP server %s: command %s is not executable on PATH"):format(config.name, config.cmd[1])
      assert(vim.fn.executable(config.cmd[1]) == 1, message)
    end
  end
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

local function check_completion_setup()
  -- The blink.cmp plugin file requires the module by itself; only setup() maps
  -- keys on InsertEnter, after an asynchronous step.
  vim.cmd("enew!")
  assert(vim.wait(5000, function()
    vim.api.nvim_exec_autocmds("InsertEnter", {})
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, "i")) do
      if vim.startswith(map.desc or "", "blink.cmp: ") then
        return true
      end
    end
    return false
  end, 100), "blink.cmp was not set up")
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

  local function check(ft, lines, lnum, keys, commented)
    vim.cmd("enew!")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.bo.filetype = ft
    for _, expected in ipairs({ commented, lines }) do
      press(lnum, keys)
      local actual = vim.api.nvim_buf_get_lines(0, 0, -1, false)
      assert(vim.deep_equal(actual, expected), ft .. " " .. keys .. ": got " .. vim.inspect(actual))
    end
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

  -- A HEEx template inside Elixir needs both parsers, which downstream flakes may omit.
  if vim.treesitter.language.add("elixir") and vim.treesitter.language.add("heex") then
    local lines = { "def render(assigns) do", '  ~H"""', "  <p>a</p>", "  <p>b</p>", '  """', "end" }
    local commented = vim.deepcopy(lines)
    commented[3], commented[4] = "  <%!-- <p>a</p> --%>", "  <%!-- <p>b</p> --%>"
    check("elixir", lines, 3, "gcc", { lines[1], lines[2], commented[3], lines[4], lines[5], lines[6] })
    check("elixir", lines, 3, "Vjgc", commented)
  end
end

local ok, err = xpcall(function()
  assert(vim.v.errmsg == "", vim.v.errmsg)
  assert(#NixNvim.failures == 0, table.concat(NixNvim.failures, "\n"))
  -- Only check enabled components: downstream flakes may disable plugins.
  local modules = {
    ["snacks-nvim"] = "snacks",
    ["persistence-nvim"] = "persistence",
    ["telescope-nvim"] = "telescope",
    ["nvim-dap"] = "dap",
    ["nvim-dap-ui"] = "dapui",
    ["nvim-treesitter"] = "nvim-treesitter",
    ["blink-cmp"] = "blink.cmp",
    ["conform-nvim"] = "conform",
    ["which-key-nvim"] = "which-key",
    ["neotest"] = "neotest",
  }
  local plugins = vim.json.decode(vim.env.NIX_NVIM_SMOKE_PLUGINS)
  -- Check initialization first: the checks below require modules and run the
  -- event loop, and either can hide a plugin that init did not set up.
  for _, plugin in ipairs(plugins) do
    local module = modules[plugin]
    if module then
      assert(package.loaded[module], module .. " was not initialized")
    end
  end
  -- A bare require, such as for which-key.add(), loads these without setting them up.
  if vim.tbl_contains(plugins, "which-key-nvim") then
    -- Read before the event loop runs: a timer sets which-key up with defaults.
    assert(require("which-key").did_setup, "which-key was not set up")
  end
  if vim.tbl_contains(plugins, "neotest") then
    assert(require("neotest").run, "neotest was not set up")
  end
  if vim.tbl_contains(plugins, "blink-cmp") then
    check_completion_setup()
  end
  if vim.tbl_contains(plugins, "blink-cmp") and vim.tbl_contains(plugins, "nvim-treesitter") then
    check_completion_docs()
  end
  if vim.tbl_contains(plugins, "nvim-treesitter") then
    check_treesitter()
  end
  check_commenting()
  for _, plugin in ipairs(plugins) do
    if plugin == "nvim-lspconfig" then
      check_lsp_servers()
      check_diagnostic_jumps()
    end
    if plugin == "conform-nvim" then
      local formatters = require("conform").formatters_by_ft.nix
      assert(vim.deep_equal(formatters, { "alejandra" }), "Nix formatting must match CI")
      assert(vim.fn.executable("alejandra") == 1, "Alejandra is missing from PATH")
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
