-- Opens real files with the real project.nvim and checks which directory the
-- editor ends up in. Repository roots win over nested project files.
local ok, err = xpcall(function()
  assert(#NixNvim.failures == 0, table.concat(NixNvim.failures, "\n"))
  -- Keep real language servers out: the test controls what attaches.
  vim.lsp.enable({ "expert", "lua_ls", "nil_ls", "tailwindcss" }, false)

  local base = vim.fn.tempname()
  vim.fn.mkdir(base, "p")
  base = assert(vim.uv.fs_realpath(base))

  local function create(path)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile({}, path)
    return path
  end

  local function repository(name)
    local root = base .. "/" .. name
    vim.fn.mkdir(root, "p")
    local init = vim.system({ "git", "init", "--quiet", root }):wait()
    assert(init.code == 0, init.stderr)
    return root
  end

  local function edit(file)
    vim.cmd.edit(vim.fn.fnameescape(file))
  end

  local function assert_cwd(expected, context)
    local cwd = vim.fn.getcwd()
    assert(cwd == expected, ("%s: expected %s, got %s"):format(context, expected, cwd))
  end

  local umbrella = repository("umbrella")
  local web = umbrella .. "/apps/web"
  create(web .. "/mix.exs")
  local nested = {
    { "mix.exs", create(web .. "/lib/web.ex") },
    { "package.json", create(umbrella .. "/assets/src/app.js") },
    { "Makefile", create(umbrella .. "/native/src/nif.c") },
  }
  create(umbrella .. "/assets/package.json")
  create(umbrella .. "/native/Makefile")

  -- The <leader>ff mapping, with only the picker stubbed.
  local function files_cwd()
    local picker, searched = Snacks.picker, nil
    Snacks.picker = {
      files = function(opts)
        searched = opts.cwd
      end,
    }
    vim.fn.maparg(vim.g.mapleader .. "ff", "n", false, true).callback()
    Snacks.picker = picker
    return searched
  end

  for _, case in ipairs(nested) do
    local marker, file = unpack(case)
    vim.api.nvim_set_current_dir(umbrella)
    edit(file)
    assert_cwd(umbrella, "Opening a file below a nested " .. marker)
    assert(files_cwd() == umbrella, "ff below a nested " .. marker .. " searched " .. tostring(files_cwd()))
    -- A manual :cd into the app does not narrow ff either.
    vim.api.nvim_set_current_dir(vim.fs.dirname(file))
    assert(files_cwd() == umbrella, "ff after :cd below " .. marker .. " searched " .. tostring(files_cwd()))
  end

  -- A language server rooted at the nested app, as Expert is. project.nvim
  -- reacts to its LspAttach, which runs before this one.
  local function server()
    local closing = false
    return {
      request = function(method, _, callback)
        callback(nil, method == "initialize" and { capabilities = {} } or vim.NIL)
        return true, 1
      end,
      notify = function()
        return true
      end,
      is_closing = function()
        return closing
      end,
      terminate = function()
        closing = true
      end,
    }
  end

  local attached = 0
  vim.api.nvim_create_autocmd("LspAttach", {
    callback = function()
      attached = attached + 1
    end,
  })
  vim.api.nvim_set_current_dir(umbrella)
  edit(web .. "/lib/web.ex")
  -- Starting inside the app shows that the attach handler moves back out.
  vim.api.nvim_set_current_dir(web)
  local id = assert(vim.lsp.start({ name = "expert", cmd = server, root_dir = web, filetypes = { "elixir" } }))
  assert(vim.wait(5000, function()
    return attached == 1
  end), "The language server did not attach")
  assert(vim.lsp.get_client_by_id(id).config.root_dir == web, "The server should be rooted at the app")
  assert_cwd(umbrella, "Attaching a server rooted at the nested app")
  edit(create(web .. "/lib/other.ex"))
  assert(vim.lsp.buf_attach_client(0, id), "Could not attach the second buffer")
  edit(web .. "/lib/web.ex")
  assert_cwd(umbrella, "Returning to a buffer with the server attached")
  assert(files_cwd() == umbrella, "ff with the server attached searched " .. tostring(files_cwd()))

  local other = repository("other")
  create(other .. "/mix.exs")
  edit(create(other .. "/lib/other.ex"))
  assert_cwd(other, "Opening a file from a second repository")
  assert(files_cwd() == other, "ff in the second repository searched " .. tostring(files_cwd()))
  edit(web .. "/lib/web.ex")
  assert_cwd(umbrella, "Returning to the first repository")

  -- Without version control there is no project to move to.
  create(base .. "/plain/mix.exs")
  edit(create(base .. "/plain/lib/plain.ex"))
  assert_cwd(umbrella, "Opening a file without version control")
end, debug.traceback)

if not ok then
  io.stderr:write(err .. "\n")
  vim.cmd("cquit 1")
else
  vim.cmd("qa!")
end
