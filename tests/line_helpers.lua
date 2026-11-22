-- What the suites of the fold line's text share: a file of given lines,
-- its fold line as chunks (each checked against the buffer as it is
-- built) and as text, and one chunk found by its text. A suite gets these
-- by `dofile(here .. "/line_helpers.lua")(t)`.
---@param t tests.Helpers
return function(t)
  local line = require("crease.line")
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
    local tab = string.rep(" ", vim.bo.tabstop)
    for index, c in ipairs(built) do
      if c[3] then
        local source = vim.api.nvim_buf_get_lines(buf, c[3] - 1, c[3], false)[1] or ""
        -- (the text is what stands there, each tab drawn as one blank or more)
        if
          source:sub(c[4] + 1, c[4] + #c[5]) ~= c[5] or not c[1]:match("^" .. vim.pesc(c[5]):gsub("\t", " +") .. "$")
        then
          unsound[#unsound + 1] = ("%s %d..%d, chunk %d: %s"):format(
            vim.fn.bufname(),
            first,
            last,
            index,
            vim.inspect(c)
          )
        end
      elseif not (c[1] == " ... " or c[1] == " ..." or c[1] == " " or c[1]:match("^{ return .* }$")) then
        -- (what has no place in the buffer is the dots, or Go's error check in one piece)
        unsound[#unsound + 1] = ("%s %d..%d, chunk %d has no place: %s"):format(
          vim.fn.bufname(),
          first,
          last,
          index,
          vim.inspect(c)
        )
      elseif c[4] or c[5] then
        unsound[#unsound + 1] = ("%s %d..%d, chunk %d has a column and no line"):format(
          vim.fn.bufname(),
          first,
          last,
          index
        )
      end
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
