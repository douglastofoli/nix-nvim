local ok, err = xpcall(function()
  assert(#NixNvim.failures == 0, table.concat(NixNvim.failures, "\n"))
  local buf = vim.api.nvim_get_current_buf()
  assert(vim.bo[buf].filetype == "elixir", "expected an Elixir buffer")
  local client
  assert(vim.wait(60000, function()
    client = vim.lsp.get_clients({ name = "expert", bufnr = buf })[1]
    return client and client.initialized
  end, 100), "Expert did not initialize and attach")
  assert(client.root_dir == vim.fs.root(buf, "mix.exs"), "unexpected Expert root")

  assert(client.config.cmd_env.SHELL == "" and vim.env.SHELL ~= "", "isolate Expert from login shells")

  local shims = vim.env.HOME .. "/shims/"
  assert(vim.fn.exepath("elixir") == shims .. "elixir", "expected the editor to retain the Elixir shim")
  assert(vim.fn.exepath("erl") == shims .. "erl", "expected the editor to retain the Erlang shim")
  local path = assert(client.config.cmd_env.PATH, "missing Expert PATH")
  local bins = vim.split(path, ":", { plain = true })
  assert(bins[1] .. "/mix" == vim.fn.exepath("mix"), "Expert must use the same Mix as the editor")
  assert(vim.fn.executable(bins[1] .. "/elixir") == 1, "missing Nix Elixir")
  assert(vim.fn.executable(bins[2] .. "/erl") == 1 and bins[2] ~= vim.env.HOME .. "/shims", "missing Nix Erlang")

  -- The project engine can still be compiling after LSP initialization.
  local uri = vim.uri_from_bufnr(buf)
  local params = { textDocument = { uri = uri }, position = { line = 3, character = 17 } }
  local deadline = vim.uv.hrtime() + 180e9
  local last, last_error
  repeat
    local reply, request_error = client:request_sync("textDocument/definition", params, 5000, buf)
    local result = reply and reply.result
    if type(result) == "table" and next(result) then
      local location = result[1] or result
      assert(location.uri == uri and location.range.start.line == 2, vim.inspect(result))
      return
    end
    local failure = request_error or (reply and reply.err) or (not reply and "request rejected")
    last = failure and vim.inspect(failure) or "empty result"
    last_error = failure and last or last_error
    if client:is_stopped() then
      break
    end
    vim.wait(1000)
  until vim.uv.hrtime() >= deadline
  error(("Expert did not resolve greeting() to its definition (stopped=%s, last=%s, last error=%s)")
    :format(client:is_stopped(), last, last_error or "none"))
end, debug.traceback)

if not ok then
  -- Only report engine milestones and failures, never the full environment or LSP traffic.
  for _, path in ipairs({ ".expert/expert.log", ".expert/project.log" }) do
    local lines = {}
    if vim.fn.filereadable(path) == 1 then
      for line in io.lines(path) do
        if line:match("%[error%]") or line:match("Engine ") or line:match("failed") then
          if not line:find("engine_meta:", 1, true) then
            table.insert(lines, line:gsub("%f[/]/%S+/%S+", "<path>"):sub(1, 240))
          end
        end
      end
    end
    for i = math.max(1, #lines - 7), #lines do
      io.stderr:write(lines[i] .. "\n")
    end
  end
  io.stderr:write(err .. "\n")
  vim.cmd("cquit 1")
else
  vim.cmd("qa!")
end
