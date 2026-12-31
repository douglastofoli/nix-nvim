-- Opens real HEEx files in Git repositories and checks when the Tailwind CSS
-- language server starts, and which binary it runs.
local TIMEOUT = 120000

local ok, err = xpcall(function()
  assert(#NixNvim.failures == 0, table.concat(NixNvim.failures, "\n"))
  -- The language server has its own check.
  vim.lsp.enable("expert", false)

  local base = vim.fn.tempname()
  vim.fn.mkdir(base, "p")
  base = assert(vim.uv.fs_realpath(base))

  local function write(path, lines)
    vim.fn.mkdir(vim.fs.dirname(path), "p")
    vim.fn.writefile(lines or {}, path)
    return path
  end

  local function repository(name)
    local root = base .. "/" .. name
    vim.fn.mkdir(root, "p")
    local init = vim.system({ "git", "init", "--quiet", root }):wait()
    assert(init.code == 0, init.stderr)
    return root
  end

  local function mix_project(root, deps)
    write(root .. "/mix.exs", {
      "defmodule Sample.MixProject do",
      "  use Mix.Project",
      '  def project, do: [app: :sample, version: "0.1.0"]',
      "end",
    })
    write(root .. "/mix.lock", vim.list_extend(vim.list_extend({ "%{" }, deps), { "}" }))
    return write(root .. "/lib/page.html.heex", { '<div class="fl"></div>' })
  end

  local function edit(file)
    vim.cmd.edit(vim.fn.fnameescape(file))
    assert(vim.bo.filetype == "heex", "expected a HEEx buffer, got " .. vim.bo.filetype)
    return vim.api.nvim_get_current_buf()
  end

  local function assert_not_attached(buf, context)
    local started = vim.wait(3000, function()
      return #vim.lsp.get_clients({ name = "tailwindcss", bufnr = buf, _uninitialized = true }) > 0
    end, 100)
    assert(not started, context .. ": the Tailwind server must not attach")
  end

  -- Phoenix lists heroicons from the tailwindlabs organization, which alone is
  -- not Tailwind.
  local plain = mix_project(repository("plain"), {
    '  "heroicons": {:git, "https://github.com/tailwindlabs/heroicons.git", "88ab3a0", [tag: "v2.1.1"]},',
  })
  assert_not_attached(edit(plain), "Mix project without Tailwind")

  local app = repository("phoenix") .. "/web"
  local page = mix_project(app, {
    '  "tailwind": {:hex, :tailwind, "0.3.1", "0000", [:mix], [], "hexpm", "0000"},',
  })
  write(app .. "/assets/css/app.css", { '@import "tailwindcss";' })
  -- A copy installed in the project must not replace the one from the flake.
  local copy = write(app .. "/node_modules/.bin/tailwindcss-language-server", {
    "#!" .. vim.env.SHELL_PATH,
    "touch " .. vim.fn.shellescape(base .. "/project-copy-ran"),
    "exit 1",
  })
  vim.fn.setfperm(copy, "rwxr-xr-x")

  local buf = edit(page)
  local client
  assert(vim.wait(TIMEOUT, function()
    client = vim.lsp.get_clients({ name = "tailwindcss", bufnr = buf })[1]
    return client and client.initialized
  end, 100), "The Tailwind server did not attach")
  assert(client.root_dir == app, "unexpected Tailwind root: " .. tostring(client.root_dir))

  assert(vim.fn.exepath("tailwindcss-language-server") == vim.env.TAILWIND_LSP, "expected the server from the flake")
  assert(vim.deep_equal(client.config.cmd, { "tailwindcss-language-server", "--stdio" }), vim.inspect(client.config.cmd))
  assert(not vim.uv.fs_stat(base .. "/project-copy-ran"), "the project copy of the server ran")
  assert(not vim.uv.fs_stat(vim.env.HOME .. "/shim-ran"), "the server on the user's PATH ran")

  assert_not_attached(edit(plain), "Mix project without Tailwind, with a server already running")

  -- The other markers from nvim-lspconfig still find a project.
  local function root_of(file)
    local found
    vim.lsp.config.tailwindcss.root_dir(vim.fn.bufadd(file), function(root)
      found = root
    end)
    return found
  end

  local config = repository("config")
  write(config .. "/tailwind.config.js")
  assert(root_of(write(config .. "/index.html")) == config, "tailwind.config.js was not detected")

  local npm = repository("npm")
  write(npm .. "/package.json", { '{ "devDependencies": { "tailwindcss": "^4.0.0" } }' })
  assert(root_of(write(npm .. "/index.html")) == npm, "tailwindcss in package.json was not detected")

  local bare = repository("bare")
  assert(root_of(write(bare .. "/index.html")) == nil, "a Git repository alone is not a Tailwind project")
end, debug.traceback)

if not ok then
  io.stderr:write(err .. "\n")
  vim.cmd("cquit 1")
else
  vim.cmd("qa!")
end
