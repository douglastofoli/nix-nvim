-- gc and gcc on top of Neovim's commenting, which picks the marker from the
-- language at the cursor. A comment can change that language (closing quote or
-- brace), so a second toggle would add another marker instead of removing it.
do
  local comment = require("vim._comment")

  local function parse()
    local parser = vim.treesitter.get_parser(0, nil, { error = false })
    if parser then
      parser:parse(true)
    end
    return parser
  end

  local function native(first, last)
    parse()
    -- Decide by the start of the line, so the cursor column does not matter.
    comment.toggle_lines(first, last, { first, #vim.fn.getline(first):match("^%s*") })
  end

  -- Comment strings of every language currently in the buffer.
  local function candidates()
    local found = { [vim.bo.commentstring] = true }
    local parser = parse()
    if parser then
      parser:for_each_tree(function(_, tree)
        for _, ft in ipairs(vim.treesitter.language.get_filetypes(tree:lang())) do
          found[vim.filetype.get_option(ft, "commentstring")] = true
        end
      end)
    end
    return found
  end

  -- The lines without the marker, or nil if any line does not carry it.
  local function strip(lines, commentstring)
    local left, right = commentstring:match("^(.-)%%s(.-)$")
    if not left then
      return nil
    end
    local pattern = "^(%s*)" .. vim.pesc(left) .. "(.*)" .. vim.pesc(right) .. "$"
    local result = {}
    for i, line in ipairs(lines) do
      local indent, text = line:match(pattern)
      if indent then
        result[i] = indent .. text
      elseif vim.trim(line) == vim.trim(left) .. vim.trim(right) then
        result[i] = ""
      else
        return nil
      end
    end
    return result
  end

  -- Lines that gc would produce from their stripped form are uncommented to it.
  -- Anything else goes to the native toggle unchanged.
  local function toggle(first, last)
    local original = vim.api.nvim_buf_get_lines(0, first - 1, last, false)
    for commentstring in pairs(candidates()) do
      local stripped = strip(original, commentstring)
      if stripped then
        vim.fn.setline(first, stripped)
        native(first, last)
        local confirmed = vim.deep_equal(vim.api.nvim_buf_get_lines(0, first - 1, last, false), original)
        vim.fn.setline(first, confirmed and stripped or original)
        if confirmed then
          return
        end
      end
    end
    native(first, last)
  end

  local function operator(mode)
    if mode == nil then
      vim.o.operatorfunc = operator
      return "g@"
    end
    local from, to = vim.fn.getpos("'["), vim.fn.getpos("']")
    -- An empty text object puts the start after the end.
    if from[2] < to[2] or (from[2] == to[2] and from[3] <= to[3]) then
      toggle(from[2], to[2])
    end
  end

  vim.keymap.set({ "n", "x" }, "gc", function()
    return operator()
  end, { expr = true, desc = "Toggle comment" })
  vim.keymap.set("n", "gcc", function()
    return operator() .. "_"
  end, { expr = true, desc = "Toggle comment line" })
end
