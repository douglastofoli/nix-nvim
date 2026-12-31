-- nvim-lspconfig's Tailwind detection without its ".git" fallback, which would
-- start the server in every Git repository.
return function(bufnr, on_dir)
  local util = require("lspconfig.util")
  local fname = vim.api.nvim_buf_get_name(bufnr)
  local markers = {}
  for _, dir in ipairs({ "", "theme/static_src/" }) do
    for _, config in ipairs({ "tailwind", "postcss" }) do
      for _, extension in ipairs({ "js", "cjs", "mjs", "ts" }) do
        table.insert(markers, dir .. config .. ".config." .. extension)
      end
    end
  end
  markers = util.insert_package_json(markers, "tailwindcss", fname)
  -- Quoted, so the tailwindlabs URL of Phoenix's heroicons does not count.
  markers = util.root_markers_with_field(markers, { "mix.lock" }, '"tailwind', fname)
  markers = util.root_markers_with_field(markers, { "Gemfile.lock" }, "tailwind", fname)
  local found = vim.fs.find(markers, { path = fname, upward = true })[1]
  if found then
    on_dir(vim.fs.dirname(found))
  end
end
