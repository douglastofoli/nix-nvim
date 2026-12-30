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

-- Show `mix <args>` in a terminal split and keep the focus where it was.
local function start(root, args)
  local origin = vim.api.nvim_get_current_win()
  local win = output_window()
  if win then
    vim.api.nvim_set_current_win(win)
    local previous = vim.api.nvim_get_current_buf()
    vim.cmd("enew")
    -- A command that is still running keeps its buffer, hidden.
    if vim.fn.jobwait({ vim.b[previous].terminal_job_id }, 0)[1] ~= -1 then
      vim.api.nvim_buf_delete(previous, {})
    end
  else
    vim.cmd("botright 15new")
  end
  vim.fn.jobstart({ "mix", unpack(args) }, { term = true, cwd = root })
  vim.b.nix_nvim_mix = true
  vim.cmd("normal! G") -- follow the output
  vim.api.nvim_set_current_win(origin)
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

-- Choose one of the tasks from `mix help`, project aliases included, and run it.
function M.pick()
  local root = project_root()
  if not root then
    return
  end
  notify("Loading Mix tasks…", vim.log.levels.INFO)
  vim.system(
    { "mix", "help" },
    { cwd = root, text = true },
    vim.schedule_wrap(function(result)
      if result.code ~= 0 then
        notify("mix help failed:\n" .. vim.trim(result.stdout .. result.stderr))
        return
      end
      local tasks = {}
      for line in vim.gsplit(result.stdout, "\n") do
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
    end)
  )
end

return M
