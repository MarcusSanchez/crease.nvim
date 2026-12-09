-- The fold line as it is drawn: its cells, one for each character, and
-- the pieces 'foldtext' takes, with the caret and labels laid over them
-- and what the window has scrolled past cut off.
local M = {}

local chunks_of = require("crease.line.chunks")
local TEXT, GROUP, LNUM, COL = chunks_of.TEXT, chunks_of.GROUP, chunks_of.LNUM, chunks_of.COL
local RAW, ALL_GROUPS, CLOSES = chunks_of.RAW, chunks_of.ALL_GROUPS, chunks_of.CLOSES

---@class crease.line.Cell
---@field ch string
---@field hl string highlight group
---@field lnum integer? buffer line, nil for drawn text
---@field col integer? 0-based byte column
---@field closes true? it is part of what closes the fold

--- The text as Vim's characters, if it is not one to a byte: a letter
--- with the accents joined to it is one, and so is a flag of two code
--- points. They are the places a cursor can be.
---@return string[]? characters nil where every byte is a character
local function characters(text)
  return text:find("[\128-\255]") and vim.fn.split(text, [[\zs]]) or nil
end

--- The fold line's cells, one per displayed character: `ch`, and for a
--- character drawn from a buffer line the line and 0-based byte column it
--- stands for (each space of an expanded tab stands for the tab).
---@param chunks crease.line.Chunk[]
---@return crease.line.Cell[]
function M.cells(chunks)
  local cells = {}
  for _, c in ipairs(chunks) do
    local lnum, text = c[LNUM], c[TEXT]
    local raw, width = lnum and c[RAW] or text, 1
    if lnum then
      local ntabs = select(2, raw:gsub("\t", ""))
      width = ntabs > 0 and (#text - (#raw - ntabs)) / ntabs or 1
    end
    local parts, byte = characters(raw), 0
    for n = 1, parts and #parts or #raw do
      local ch = parts and parts[n] or raw:sub(n, n)
      local tab = lnum and ch == "\t"
      for _ = 1, tab and width or 1 do
        cells[#cells + 1] =
          { ch = tab and " " or ch, hl = c[GROUP], lnum = lnum, col = lnum and c[COL] + byte, closes = c[CLOSES] }
      end
      byte = byte + #ch
    end
  end
  return cells
end

--- A piece's groups (lowest first, a blank between) as they are handed
--- to Vim: a list, laid over the group for ordinary text. Vim draws a
--- fold line's text in `Folded`'s colour wherever the groups given set
--- none: bold alone, an underline, a syntax item with no look of its own.
--- In an open line such text has ordinary text's colour.
---@type table<string, string|string[]>
local over_text = setmetatable({ CreaseText = "CreaseText" }, {
  __index = function(known, groups)
    local all = { "CreaseText" }
    for group in groups:gmatch("%S+") do
      all[#all + 1] = group
    end
    known[groups] = all
    return all
  end,
})

--- The chunks as 'foldtext' takes them, `{ text, group }` only, with the
--- cell at index `cursor` (if any) drawn as the caret, and the first
--- `leftcol` columns dropped: Vim draws a fold line from column one however
--- far the window is scrolled sideways, so with 'nowrap' a folded line
--- stayed put while every real line scrolled away. A cell is a character,
--- and a character may be two columns wide: one cut in half by the
--- window's edge is drawn `<`, as Vim draws it in a line that is open.
---@param chunks crease.line.Chunk[]
---@param cursor integer?
---@param leftcol integer?
---@param labels table<integer, string[]>?
function M.render(chunks, cursor, leftcol, labels)
  local over = over_text
  -- what to draw differently, by cell: a label's text and highlight, the
  -- caret's highlight over the cell's own
  local marks = {} ---@type table<integer, { text: string?, hl: string }>
  for cell, l in pairs(labels or {}) do
    marks[cell] = { text = l[1], hl = l[2] }
  end
  if cursor then
    marks[cursor] = { text = marks[cursor] and marks[cursor].text, hl = "CreaseCaret" }
  end
  local marked = next(marks) ~= nil
  local skip = leftcol or 0 -- columns still to drop
  local out, seen = {}, 0 -- seen: the cells gone by
  for _, c in ipairs(chunks) do
    local text, group = c[TEXT], c[ALL_GROUPS] or c[GROUP]
    -- (nothing to drop and nothing to mark, as on most lines: the chunk as it is)
    local parts = (skip > 0 or marked) and characters(text) or nil
    local count = parts and #parts or #text
    local touched = skip > 0
    if marked and not touched then
      for cell = seen + 1, seen + count do
        if marks[cell] then
          touched = true
          break
        end
      end
    end
    if not touched then
      if text ~= "" then
        out[#out + 1] = { text, over[group] }
      end
    elseif not parts and skip >= count then
      skip = skip - count
    else
      local run = "" -- the chunk's unmarked characters, kept together
      for n = 1, count do
        local ch = parts and parts[n] or text:sub(n, n)
        local columns = #ch == 1 and 1 or vim.fn.strwidth(ch)
        if skip > 0 and skip >= columns then
          skip = skip - columns
        else
          local m = marks[seen + n]
          local drawn, hl = m and m.text or ch, m and m.hl
          if m and m.text and columns > 1 then
            -- (a label narrower than the character it stands on is given
            -- the rest of its columns: what follows keeps its place)
            drawn = drawn .. (" "):rep(columns - vim.fn.strwidth(drawn))
          end
          if skip > 0 then -- two columns wide, and the window's edge between them
            drawn, hl, skip = string.rep("<", columns - skip), "NonText", 0
          end
          if hl then
            if run ~= "" then
              out[#out + 1] = { run, over[group] }
              run = ""
            end
            out[#out + 1] = { drawn, over[hl] }
          else
            run = run .. ch
          end
        end
      end
      if run ~= "" then
        out[#out + 1] = { run, over[group] }
      end
    end
    seen = seen + count
  end
  local past = skip == 0 and marks[seen + 1] -- a label after the line's last character
  if past and past.text then
    out[#out + 1] = { past.text, over[past.hl] }
  end
  return out
end

return M
