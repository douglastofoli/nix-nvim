local ok, err = xpcall(function()
  local buf = vim.api.nvim_get_current_buf()
  assert(vim.bo[buf].filetype == "elixir", "expected an Elixir buffer")
  local client
  assert(vim.wait(60000, function()
    client = vim.lsp.get_clients({ name = "expert", bufnr = buf })[1]
    return client and client.initialized
  end, 100), "Expert did not initialize and attach")
  assert(client.root_dir == vim.fs.root(buf, "mix.exs"), "unexpected Expert root")

  -- The project engine can still be compiling after LSP initialization.
  local uri = vim.uri_from_bufnr(buf)
  local params = { textDocument = { uri = uri }, position = { line = 3, character = 17 } }
  local deadline = vim.uv.hrtime() + 180e9
  repeat
    local reply = client:request_sync("textDocument/definition", params, 5000, buf)
    local result = reply and reply.result
    if type(result) == "table" and next(result) then
      local location = result[1] or result
      assert(location.uri == uri and location.range.start.line == 2, vim.inspect(result))
      return
    end
    vim.wait(1000)
  until vim.uv.hrtime() >= deadline
  error("Expert did not resolve greeting() to its definition")
end, debug.traceback)

if not ok then
  io.stderr:write(err .. "\n")
  vim.cmd("cquit 1")
else
  vim.cmd("qa!")
end
