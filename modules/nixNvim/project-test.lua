-- Opens real files with the real project.nvim and checks which directory the
-- editor ends up in. Repository roots win over nested project files.
local ok, err = xpcall(function()
  -- Keep real language servers out: the test controls what attaches.
  vim.lsp.enable({ "expert", "lua_ls", "nil_ls" }, false)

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

  for _, case in ipairs(nested) do
    local marker, file = unpack(case)
    vim.api.nvim_set_current_dir(umbrella)
    edit(file)
    assert_cwd(umbrella, "Opening a file below a nested " .. marker)
  end
end, debug.traceback)

if not ok then
  io.stderr:write(err .. "\n")
  vim.cmd("cquit 1")
else
  vim.cmd("qa!")
end
