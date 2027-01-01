-- Opens real HEEx files in Git repositories and checks when the Tailwind CSS
-- language server starts, which binary it runs, what it completes and that
-- Expert shares the buffer.
local TIMEOUT = 120000

local ok, err = xpcall(function()
  assert(#NixNvim.failures == 0, table.concat(NixNvim.failures, "\n"))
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
    return write(root .. "/lib/page.html.heex", { '<div class="fl"></div>', '<div class="bg-br"></div>' })
  end

  local function edit(file)
    vim.cmd.edit(vim.fn.fnameescape(file))
    assert(vim.bo.filetype == "heex", "expected a HEEx buffer, got " .. vim.bo.filetype)
    return vim.api.nvim_get_current_buf()
  end

  local function attached(name, buf)
    local client
    assert(vim.wait(TIMEOUT, function()
      client = vim.lsp.get_clients({ name = name, bufnr = buf })[1]
      return client and client.initialized
    end, 100), name .. " did not attach")
    return client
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
  local plain_buf = edit(plain)
  assert_not_attached(plain_buf, "Mix project without Tailwind")
  -- project.nvim moves to the buffer of any LspAttach, even one in the
  -- background, so let Expert finish here before checking the directory.
  attached("expert", plain_buf)

  local phoenix = repository("phoenix")
  local app = phoenix .. "/web"
  local page = mix_project(app, {
    '  "tailwind": {:hex, :tailwind, "0.3.1", "0000", [:mix], [], "hexpm", "0000"},',
  })
  write(app .. "/assets/css/app.css", { '@import "tailwindcss";', "@theme { --color-brand: #123456; }" })
  -- A copy installed in the project must not replace the one from the flake.
  local copy = write(app .. "/node_modules/.bin/tailwindcss-language-server", {
    "#!" .. vim.env.SHELL_PATH,
    "touch " .. vim.fn.shellescape(base .. "/project-copy-ran"),
    "exit 1",
  })
  vim.fn.setfperm(copy, "rwxr-xr-x")

  local buf = edit(page)
  local client = attached("tailwindcss", buf)
  assert(client.root_dir == app, "unexpected Tailwind root: " .. tostring(client.root_dir))

  assert(vim.fn.exepath("tailwindcss-language-server") == vim.env.TAILWIND_LSP, "expected the server from the flake")
  assert(vim.deep_equal(client.config.cmd, { "tailwindcss-language-server", "--stdio" }), vim.inspect(client.config.cmd))
  assert(not vim.uv.fs_stat(base .. "/project-copy-ran"), "the project copy of the server ran")
  assert(not vim.uv.fs_stat(vim.env.HOME .. "/shim-ran"), "the server on the user's PATH ran")

  assert(attached("expert", buf).root_dir == app, "unexpected Expert root")
  assert(vim.lsp.buf_is_attached(buf, client.id), "Expert must not replace the Tailwind server")
  assert(vim.fn.getcwd() == phoenix, "the servers moved the working directory to " .. vim.fn.getcwd())

  -- The column is right after the partial class name on each line.
  local function complete(line, character, class)
    local params = {
      textDocument = { uri = vim.uri_from_bufnr(buf) },
      position = { line = line, character = character },
    }
    local last
    local found = vim.wait(TIMEOUT, function()
      local reply, request_error = client:request_sync("textDocument/completion", params, 10000, buf)
      local result = reply and reply.result
      last = request_error or (reply and reply.err) or (result and #(result.items or result))
      return vim.iter(result and (result.items or result) or {}):any(function(item)
        return item.label == class
      end)
    end, 500)
    assert(found, ("no %s completion, last reply: %s"):format(class, vim.inspect(last)))
  end

  complete(0, 14, "flex")
  -- Defined only by the project's stylesheet.
  complete(1, 17, "bg-brand")

  assert_not_attached(edit(plain), "Mix project without Tailwind, with a server already running")
  edit(page)
  assert(vim.fn.getcwd() == phoenix, "returning to the buffer moved to " .. vim.fn.getcwd())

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
