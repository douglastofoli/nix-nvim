-- Drives the Elixir <leader>m mappings against a real Mix project. The project
-- path has a space, and Neovim is started outside of it.
local TIMEOUT = 120000

local function wait_for(what, predicate)
  assert(vim.wait(TIMEOUT, predicate, 50), "Timed out waiting for " .. what)
end

local ok, err = xpcall(function()
  assert(#NixNvim.failures == 0, table.concat(NixNvim.failures, "\n"))
  -- The language server has its own check.
  vim.lsp.enable("expert", false)

  local root = assert(vim.uv.fs_realpath("sample project"))
  local function press(key)
    local map = vim.fn.maparg(vim.g.mapleader .. key, "n", false, true)
    assert(type(map.callback) == "function", "Missing Lua mapping: " .. key)
    map.callback()
  end

  local function exists(name)
    return vim.uv.fs_stat(root .. "/" .. name) ~= nil
  end

  local function output_buffers()
    return vim.tbl_filter(function(buf)
      return vim.b[buf].nix_nvim_mix == true
    end, vim.api.nvim_list_bufs())
  end

  local function output_window()
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      if vim.b[vim.api.nvim_win_get_buf(win)].nix_nvim_mix then
        return win
      end
    end
  end

  -- Notifications open floating windows; count only the splits.
  local function splits()
    return #vim.tbl_filter(function(win)
      return vim.api.nvim_win_get_config(win).relative == ""
    end, vim.api.nvim_tabpage_list_wins(0))
  end

  local function text(buf)
    return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
  end

  local function running(buf)
    return vim.fn.jobwait({ vim.b[buf].terminal_job_id }, 0)[1] == -1
  end

  local exit_status = {}
  vim.api.nvim_create_autocmd("TermClose", {
    callback = function(event)
      exit_status[event.buf] = vim.v.event.status
    end,
  })

  -- Wait for the command in the output window and return its buffer.
  local function finished()
    local buf = vim.api.nvim_win_get_buf((assert(output_window(), "Mix output is not visible")))
    local done = vim.wait(TIMEOUT, function()
      return exit_status[buf] ~= nil
    end, 50)
    assert(done, "Timed out waiting for mix to exit:\n" .. text(buf))
    assert(exit_status[buf] == 0, "mix failed:\n" .. text(buf))
    -- The output must stay on screen after a successful exit.
    vim.wait(200)
    local win = assert(output_window(), "Mix output closed on exit")
    assert(vim.api.nvim_win_get_buf(win) == buf, "Mix output was replaced on exit")
    return buf
  end

  vim.o.columns = 200
  vim.cmd.edit(vim.fn.fnameescape(root .. "/test/sample_test.exs"))
  local editor = vim.api.nvim_get_current_win()
  -- project.nvim moves to a repository root, which need not be the Mix project;
  -- Mix must not depend on the current directory.
  vim.cmd.cd(vim.fn.fnameescape(vim.fs.dirname(root)))

  local function assert_editing()
    assert(vim.api.nvim_get_current_win() == editor, "Focus left the edited file")
    assert(vim.api.nvim_get_mode().mode == "n", "Editor left Normal mode")
  end

  local function assert_error(key, message)
    local notify, notes = vim.notify, {}
    vim.notify = function(note)
      table.insert(notes, note)
    end
    press(key)
    vim.notify = notify
    assert(#notes == 1 and notes[1]:find(message, 1, true), key .. ": " .. vim.inspect(notes))
  end

  -- Installed after the file is open: plugins replace vim.notify when loading.
  local notes, forward = {}, vim.notify
  vim.notify = function(note, ...)
    table.insert(notes, note)
    return forward(note, ...)
  end

  local function noted(message)
    return vim.iter(notes):any(function(note)
      return note:find(message, 1, true) ~= nil
    end)
  end

  -- mt returns while the tests still wait for the editor.
  press("mt")
  assert_editing()
  local tests = vim.api.nvim_win_get_buf((assert(output_window(), "Mix output is not visible")))
  wait_for("the test to start", function()
    return exists("ran_first")
  end)
  assert(running(tests), "mix test should still be running")
  vim.api.nvim_buf_set_lines(0, -1, -1, false, { "# edited while mix runs" })
  vim.cmd.write()

  -- A second command reuses the window without killing the first one.
  press("mc")
  assert_editing()
  assert(splits() == 2, "Expected one Mix output window")
  local compile = finished()
  assert(compile ~= tests and running(tests), "The running command was stopped")

  vim.fn.writefile({}, root .. "/gate")
  wait_for("the hidden command to report", function()
    return noted("mix test finished")
  end)
  assert(not vim.api.nvim_buf_is_valid(tests), "A hidden successful command should be dropped")

  -- mT runs only the test at the cursor, with a space in the file path.
  for _, name in ipairs({ "ran_first", "ran_second" }) do
    os.remove(root .. "/" .. name)
  end
  vim.fn.search("test \"second\"")
  press("mT")
  assert_editing()
  finished()
  assert(exists("ran_second") and not exists("ran_first"), "mT did not run just the test at the cursor")
  assert(not vim.api.nvim_buf_is_valid(compile), "A finished output buffer should be dropped")

  -- A failure that happens while hidden is reported and put back on screen,
  -- whether another command took the window or the split was closed.
  local function start_failing()
    os.remove(root .. "/gate_fail")
    notes = {}
    vim.fn.search("test \"third\"", "w")
    press("mT")
    return vim.api.nvim_win_get_buf((assert(output_window(), "Mix output is not visible")))
  end

  local function assert_revealed(buf)
    vim.fn.writefile({}, root .. "/gate_fail")
    wait_for("the failure to show", function()
      local win = output_window()
      return noted("failed (exit") and win ~= nil and vim.api.nvim_win_get_buf(win) == buf
        and text(buf):find("boom", 1, true) ~= nil
    end)
    assert_editing()
    assert(splits() == 2, "Expected one Mix output window")
    assert(#output_buffers() == 1, "Finished output buffers accumulated")
  end

  local failing = start_failing()
  press("mc")
  finished()
  assert_revealed(failing)

  failing = start_failing()
  vim.api.nvim_win_close(output_window(), false)
  assert_revealed(failing)

  -- A running command keeps its window; the failure gets a second split.
  failing = start_failing()
  os.remove(root .. "/gate")
  press("mt")
  local busy_win = assert(output_window())
  local busy = vim.api.nvim_win_get_buf(busy_win)
  vim.fn.writefile({}, root .. "/gate_fail")
  wait_for("the failure to show", function()
    return #vim.fn.win_findbuf(failing) == 1
  end)
  assert_editing()
  assert(vim.api.nvim_win_get_buf(busy_win) == busy and running(busy), "The running command lost its window")
  assert(splits() == 3, "Expected a second output split")
  vim.api.nvim_win_close(vim.fn.win_findbuf(failing)[1], false)
  vim.fn.writefile({}, root .. "/gate")
  wait_for("the running command to finish", function()
    return not running(busy)
  end)

  -- Closing the split and running again does not pile buffers up.
  for _ = 1, 2 do
    vim.api.nvim_win_close(output_window(), false)
    press("mc")
    finished()
    assert(#output_buffers() == 1, "Finished output buffers accumulated")
  end

  -- mx lists the tasks without blocking, then runs the chosen one.
  local select, offered, choose = vim.ui.select, nil, nil
  vim.ui.select = function(items, opts, on_choice)
    offered, choose = vim.tbl_map(opts.format_item, items), function(name)
      on_choice(vim.iter(items):find(function(task)
        return task.name == name
      end))
    end
  end
  press("mx")
  assert(offered == nil, "mx should not wait for mix help")
  wait_for("the task list", function()
    return offered ~= nil
  end)
  vim.ui.select = select
  local listed = table.concat(offered, "\n")
  for _, name in ipairs({ "compile", "test", "sample.hello" }) do
    assert(listed:find("\n" .. name .. "  ", 1, true), "Missing task " .. name .. ":\n" .. listed)
  end
  choose("sample.hello")
  assert_editing()
  local hello = finished()
  assert(text(hello):find("hello 100", 1, true), "Missing alias output:\n" .. text(hello))
  local last = vim.api.nvim_win_call(output_window(), function()
    return vim.fn.line("w$")
  end)
  assert(last == vim.api.nvim_buf_line_count(hello), "The output window did not follow the output")

  -- A second mx while loading is ignored, and a list that arrives after the
  -- user changed buffer or mode is dropped.
  local selects = 0
  vim.ui.select = function()
    selects = selects + 1
  end
  local function loads()
    return #vim.tbl_filter(function(note)
      return note:find("Loading Mix tasks", 1, true) ~= nil
    end, notes)
  end
  local function assert_dropped(move, back)
    notes = {}
    press("mx")
    press("mx")
    assert(loads() == 1, "A second mx should be ignored while loading")
    move()
    wait_for("the late task list", function()
      return noted("press <leader>mx again")
    end)
    back()
    assert(selects == 0, "A late task list must not open the picker")
  end
  local edited = vim.api.nvim_get_current_buf()
  assert_dropped(function()
    vim.cmd.enew()
  end, function()
    vim.api.nvim_set_current_buf(edited)
  end)
  assert_dropped(function()
    vim.cmd("normal! v")
    assert(vim.api.nvim_get_mode().mode == "v", "Expected Visual mode")
  end, function()
    vim.cmd("normal! " .. vim.keycode("<Esc>"))
  end)
  vim.ui.select = select

  -- Errors are reported without opening anything.
  local count = #output_buffers()
  local path = vim.env.PATH
  vim.env.PATH = ""
  assert_error("mt", "mix is not available")
  assert_error("mx", "mix is not available")
  vim.env.PATH = path

  local outside = vim.fs.dirname(root) .. "/no project"
  vim.fn.mkdir(outside, "p")
  vim.cmd.edit(vim.fn.fnameescape(outside .. "/loose.ex"))
  for _, key in ipairs({ "mt", "mT", "mc", "mx" }) do
    assert_error(key, "No mix.exs")
  end
  assert(#output_buffers() == count, "A failed command must not open a terminal")

  -- A broken project is reported instead of offering an empty list.
  vim.fn.writefile({ "defmodule Broken do" }, outside .. "/mix.exs")
  local notify, failure = vim.notify, nil
  vim.notify = function(note)
    if note:find("mix help failed", 1, true) then
      failure = note
    end
  end
  -- The second round shows that a failure clears the loading state.
  for _ = 1, 2 do
    failure = nil
    press("mx")
    wait_for("the mix help error", function()
      return failure ~= nil
    end)
  end
  vim.notify = notify

  -- A saved session must not bring a Mix terminal back: only the program name
  -- is kept, so restoring it would run the default task.
  local file = root .. "/test/sample_test.exs"
  vim.cmd.edit(vim.fn.fnameescape(file))
  vim.api.nvim_exec_autocmds("UIEnter", {}) -- persistence is set up here
  press("mc")
  finished()
  require("persistence").save()
  vim.cmd("silent! %bwipeout!")
  local started = 0
  vim.api.nvim_create_autocmd("TermOpen", {
    callback = function()
      started = started + 1
    end,
  })
  require("persistence").load()
  assert(vim.fn.bufexists(file) == 1, "The edited file was not restored")
  assert(started == 0, "Restoring the session started a terminal")
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    local name = vim.api.nvim_buf_get_name(buf)
    assert(not vim.startswith(name, "term://"), "Restored a terminal: " .. name)
  end
end, debug.traceback)

if not ok then
  io.stderr:write(err .. "\n")
  vim.cmd("cquit 1")
else
  vim.cmd("qa!")
end
