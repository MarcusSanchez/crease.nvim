-- What the syntax tree says about brackets: where one closes, where the
-- one that closes here was opened, where a wrapped tag ends. For a buffer
-- with a parser; nothing is said for one without.
local M = {}

--- Buffers that were found to have no parser, each with the filetype it
--- had then. Neovim keeps no note of a parser it did not find, and looks
--- through the whole runtimepath again each time it is asked: a
--- millisecond and more, for every fold line of a language that only a
--- server knows.
local unparsed = {} ---@type table<integer, string>

--- The buffer's syntax tree, parsed, if there is a parser for it. (Asking
--- for a node parses nothing: the tree has to be current first.)
---@return vim.treesitter.LanguageTree? parser, TSTree? tree
local function parsed(buf, lnum)
  local filetype = vim.bo[buf].filetype
  if unparsed[buf] == filetype then
    return
  end
  local lang = vim.treesitter.language.get_lang(filetype)
  local ok, parser = pcall(vim.treesitter.get_parser, buf, lang)
  if not (ok and parser) then
    unparsed[buf] = filetype
    return
  end
  return parser, parser:parse({ lnum - 1, lnum })[1]
end

--- The smallest named node at a place in the buffer (1-based line and
--- byte column), if the buffer has a parser.
---@return TSNode?
local function node_at(buf, lnum, col)
  if not parsed(buf, lnum) then
    return
  end
  local ok, node =
    pcall(vim.treesitter.get_node, { bufnr = buf, pos = { lnum - 1, col - 1 }, ignore_injections = true })
  return ok and node or nil
end

--- The line holding the opener that the bracket at (lnum, col) closes,
--- via the treesitter node ending at that bracket; and whether that line
--- is the rest of the statement that line `from` begins (a condition's
--- brace, the last call of a chain) and not a statement of its own inside
--- it: nothing between the two in the tree begins a line.
---@return integer? opener, boolean? rest
local function opening_line(buf, lnum, col, from)
  local node = node_at(buf, lnum, col)
  if not node then
    return
  end
  while node do
    local erow, ecol = node:end_()
    if erow == lnum - 1 and ecol == col then
      break
    end
    node = node:parent()
  end
  if not node then
    return
  end
  local rest, above = true, node:parent()
  while above do
    local row, column = above:start()
    if row + 1 <= from then
      break
    end
    local text = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1] or ""
    if column == #text:match("^%s*") then
      rest = false -- (a statement that begins a line of its own: a clause's last, an if's only one)
      break
    end
    above = above:parent()
  end
  return node:start() + 1, rest
end

--- For a line that starts an opening tag whose attributes wrap (`<a`
--- without its `>`): the line the tag ends on, via treesitter.
local function tag_end_line(buf, lnum, line)
  local col = #line:match("^%s*") + 1
  if not line:match("^%s*<[%w%.%-_]*") or line:find(">", col, true) then
    return
  end
  local node = node_at(buf, lnum, col)
  if not node then
    return
  end
  local tags =
    { jsx_opening_element = true, jsx_self_closing_element = true, start_tag = true, self_closing_tag = true }
  while node and not tags[node:type()] do
    node = node:parent()
  end
  if not node then
    return
  end
  return node:end_() + 1
end

--- The 1-based line where the bracket at (lnum, col) is closed, per the
--- syntax tree: the bracket's parent node (parameters, arguments, a block)
--- ends on that line. nil when treesitter can't say.
local function closing_line(buf, lnum, col)
  local node = node_at(buf, lnum, col)
  if not node then
    return
  end
  -- get_node returns the smallest *named* node at the position: for `(`
  -- that's the parameter/argument list itself, for `{` the block: the
  -- bracketed node, which starts right at the bracket. Walk up while the
  -- node doesn't start there.
  while node do
    local srow, scol = node:start()
    if srow == lnum - 1 and scol == col - 1 then
      break
    end
    node = node:parent()
  end
  if not node then
    return
  end
  local erow = node:end_()
  return erow + 1
end

M.unparsed, M.parsed = unparsed, parsed
M.opening_line, M.tag_end_line, M.closing_line = opening_line, tag_end_line, closing_line

return M
