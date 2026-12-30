-- Asynchronous Mix commands for the Elixir <leader>m mappings.
local M = {}

local function notify(message, level)
  vim.notify(message, level or vim.log.levels.ERROR, { title = "Mix" })
end

-- The Mix project of the current buffer, or the umbrella root when there is one.
local function project_root()
  local root = require("elixir.utils").root_dir(vim.api.nvim_buf_get_name(0))
  if not root then
    notify("No mix.exs found for the current buffer")
  elseif vim.fn.executable("mix") == 0 then
    notify("mix is not available; start Neovim from the project's dev shell")
  else
    return root
  end
end

local function output_window()
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.b[vim.api.nvim_win_get_buf(win)].nix_nvim_mix then
      return win
    end
  end
end

-- Finished output that is no longer on screen has nothing left to show.
local function prune()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.b[buf].nix_nvim_mix_done and #vim.fn.win_findbuf(buf) == 0 then
      vim.api.nvim_buf_delete(buf, { force = true })
    end
  end
end

-- Put a failure back on screen without moving the focus. A running command
-- keeps its window.
local function reveal(buf)
  local win = output_window()
  if win and vim.b[vim.api.nvim_win_get_buf(win)].nix_nvim_mix_done then
    vim.api.nvim_win_set_buf(win, buf)
    prune()
  else
    win = vim.api.nvim_open_win(buf, false, { split = "below", win = -1, height = 15 })
  end
  vim.api.nvim_win_set_cursor(win, { vim.api.nvim_buf_line_count(buf), 0 })
end

-- A command that ends while hidden still has to report its result.
local function on_exit(buf, command, code)
  -- Nothing to report when the buffer was closed or Neovim is quitting.
  if not vim.api.nvim_buf_is_loaded(buf) or vim.v.exiting ~= vim.NIL then
    return
  end
  vim.b[buf].nix_nvim_mix_done = true
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.api.nvim_win_get_buf(win) == buf then
      return
    end
  end
  if code == 0 then
    notify(command .. " finished", vim.log.levels.INFO)
    prune()
  else
    notify(command .. " failed (exit " .. code .. ")")
    reveal(buf)
  end
end

-- Show `mix <args>` in a terminal split and keep the focus where it was.
local function start(root, args)
  local origin = vim.api.nvim_get_current_win()
  local win = output_window()
  if win then
    vim.api.nvim_set_current_win(win)
    vim.cmd("enew") -- a command that is still running keeps its buffer, hidden
  else
    vim.cmd("botright 15new")
  end
  local buf = vim.api.nvim_get_current_buf()
  local command = "mix " .. table.concat(args, " ")
  vim.fn.jobstart({ "mix", unpack(args) }, {
    term = true,
    cwd = root,
    on_exit = vim.schedule_wrap(function(_, code)
      on_exit(buf, command, code)
    end),
  })
  vim.b.nix_nvim_mix = true
  vim.cmd("normal! G") -- follow the output
  vim.api.nvim_set_current_win(origin)
  prune()
end

function M.run(args)
  local root = project_root()
  if root then
    start(root, args)
  end
end

function M.test_at_cursor()
  local file = vim.api.nvim_buf_get_name(0)
  if file == "" then
    notify("Save the file before running the test at the cursor")
    return
  end
  M.run({ "test", file .. ":" .. vim.api.nvim_win_get_cursor(0)[1] })
end

local function choose(root, output)
  local tasks = {}
  for line in vim.gsplit(output, "\n") do
    local name, description = line:match("^mix%s+(%S+)%s+#%s*(.*)")
    if name then
      table.insert(tasks, { name = name, description = description })
    end
  end
  vim.ui.select(tasks, {
    prompt = "Mix task",
    format_item = function(task)
      return task.name .. "  " .. task.description
    end,
  }, function(task)
    if task then
      start(root, { task.name })
    end
  end)
end

local loading = false

-- Choose one of the tasks from `mix help`, project aliases included, and run it.
function M.pick()
  if loading then
    return
  end
  local root = project_root()
  if not root then
    return
  end
  local buf, mode = vim.api.nvim_get_current_buf(), vim.api.nvim_get_mode().mode

  local function done(result)
    loading = false
    if result.code ~= 0 then
      local output = vim.trim((result.stdout or "") .. (result.stderr or ""))
      notify("mix help failed (exit " .. result.code .. "):\n" .. output)
    elseif vim.api.nvim_get_current_buf() ~= buf or vim.api.nvim_get_mode().mode ~= mode then
      -- A picker opening now could take keys meant for something else.
      notify("Mix tasks are ready; press <leader>mx again to choose", vim.log.levels.INFO)
    else
      choose(root, result.stdout)
    end
  end

  loading = true
  notify("Loading Mix tasks…", vim.log.levels.INFO)
  -- The timeout keeps a hung command from disabling the mapping for good.
  local spawned, err =
    pcall(vim.system, { "mix", "help" }, { cwd = root, text = true, timeout = 120000 }, vim.schedule_wrap(done))
  if not spawned then
    loading = false
    notify("mix help failed: " .. err)
  end
end

return M
