-- Runs in an editor where one plugin snippet raises: everything after it must
-- still be set up, and the failure must be reported by name.
local ok, err = xpcall(function()
  local plugins = vim.json.decode(vim.env.NIX_NVIM_SMOKE_PLUGINS)
  local function enabled(name)
    return vim.tbl_contains(plugins, name)
  end

  assert(_G.after_failure, "The plugin after the failing one did not run")
  assert(_G.after_failure.leaked == nil, "A local leaked from one plugin snippet into the next")

  local toggle = vim.fn.maparg(vim.g.mapleader .. "tn", "n", false, true)
  assert(type(toggle.callback) == "function", "Missing global keymap")
  local number = vim.o.number
  toggle.callback()
  assert(vim.o.number ~= number, "The global keymap did not run")

  if enabled("elixir-tools-nvim") and enabled("which-key-nvim") then
    vim.cmd("enew!")
    vim.bo.filetype = "elixir"
    local map = vim.fn.maparg(vim.g.mapleader .. "mt", "n", false, true)
    assert(map.desc == "Mix test", "The Elixir FileType autocmd did not run")
  end

  assert(#NixNvim.failures == 1, "Unexpected failures: " .. vim.inspect(NixNvim.failures))

  local function reported(message)
    return message:find("plugin 'test.fails' failed to load", 1, true) and message:find("forced failure", 1, true)
  end
  local seen
  if enabled("nvim-notify") then
    assert(vim.wait(5000, function()
      for _, note in ipairs(require("notify").history()) do
        local message = table.concat(note.message, "\n")
        if reported(message) and note.level == "ERROR" then
          seen = message
        end
      end
      return seen ~= nil
    end), "The failure was not shown to the user")
  else
    assert(vim.wait(5000, function()
      seen = vim.api.nvim_exec2("messages", { output = true }).output
      return reported(seen) ~= nil
    end), "The failure was not shown to the user")
  end
  io.stdout:write(seen .. "\n")
end, debug.traceback)

if not ok then
  io.stderr:write(err .. "\n")
  vim.cmd("cquit 1")
else
  vim.cmd("qa!")
end
