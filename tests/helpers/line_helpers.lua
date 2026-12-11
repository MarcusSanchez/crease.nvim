-- What the suites of the fold line's text share: a file of given lines,
-- its fold line as chunks (each checked against the buffer as it is
-- built) and as text, and one chunk found by its text. A suite gets these
-- by `dofile(here .. "/helpers/line_helpers.lua")(t)`.
---@param t tests.Helpers
return function(t)
  local line = require("crease.line")
  local pieces = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/pieces.lua")
  require("crease").setup()
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h")
  local files = 0
  --- A new file of the lines, named with the extension; tabs are 4 wide.
  --- `treesitter`: have treesitter colour it, where Neovim would not by itself.
  local function file(extension, lines, treesitter)
    files = files + 1
    vim.cmd.edit(vim.fn.fnameescape(("%s/line%d.%s"):format(dir, files, extension)))
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.bo.tabstop = 4
    if treesitter then
      vim.treesitter.start()
    end
    return vim.api.nvim_get_current_buf()
  end
  local unsound = {} -- chunks that do not stand for the buffer text they say they do
  --- The fold line for lines first..last of the current buffer: its chunks.
  local function chunks(first, last)
    local buf = vim.api.nvim_get_current_buf()
    local built = line.build(buf, first, last)
    for _, fault in ipairs(pieces(buf, first, last, built)) do
      unsound[#unsound + 1] = vim.fn.bufname() .. " " .. fault
    end
    return built
  end
  --- The same as the text it shows.
  local function reads(first, last)
    local out = {}
    for _, c in ipairs(chunks(first, last)) do
      out[#out + 1] = c[1]
    end
    return table.concat(out)
  end
  --- The chunk whose text is `text`: its group, line and column.
  local function piece(built, text, nth)
    local seen = 0
    for _, c in ipairs(built) do
      if c[1] == text then
        seen = seen + 1
        if seen == (nth or 1) then
          return { c[2], c[3], c[4] }
        end
      end
    end
  end
  return { file = file, chunks = chunks, reads = reads, piece = piece, unsound = unsound }
end
