-- Chunks: the pieces a fold line is built of, each a stretch of one buffer
-- line (or text that is only drawn), and the cutting of them.
local M = {}

---@class crease.line.Chunk
---@field [1] string text as displayed (tabs expanded)
---@field [2] string highlight group
---@field [3] integer? buffer line the text comes from
---@field [4] integer? 0-based byte column it starts at there
---@field [5] string? the raw text there (tabs unexpanded)
---@field [6] string? every group that colours it, lowest first, where [2] is not the only one
---@field [7] true? it closes the fold: the end of what the fold hides, though drawn in a colour of its own

--- A chunk's places by name: a chunk is a list (a text and a group
--- first, as 'foldtext' takes a piece), and its places are read and
--- written by these.
local TEXT, GROUP, LNUM, COL, RAW, ALL_GROUPS, CLOSES = 1, 2, 3, 4, 5, 6, 7

--- A chunk's text from expanded byte i to j (to its end without j), with
--- its origin moved along: the raw text and its 0-based column, through
--- the tabs the expansion widened.
local function slice(c, i, j)
  local text, raw = c[TEXT], c[RAW]
  j = j or #text
  local out = { text:sub(i, j), c[GROUP] }
  if raw then
    local ntabs = select(2, raw:gsub("\t", ""))
    local width = ntabs > 0 and (#text - (#raw - ntabs)) / ntabs or 1
    local map, e = {}, 0 -- expanded byte -> raw byte
    for r = 1, #raw do
      for _ = 1, raw:sub(r, r) == "\t" and width or 1 do
        e = e + 1
        map[e] = r
      end
    end
    if map[i] then
      out[LNUM], out[COL], out[RAW] = c[LNUM], c[COL] + map[i] - 1, raw:sub(map[i], map[j] or #raw)
    end
  end
  out[ALL_GROUPS] = c[ALL_GROUPS]
  return out
end

--- Of a line's chunks, what stands in its columns `from` to `to` (1-based
--- bytes of the line itself, to its end without `to`). A place in the
--- line is not a place in what is drawn: a tab is one byte there and
--- several here.
---@param chunks crease.line.Chunk[] of one line, each with its place in it
---@return crease.line.Chunk[]
local function between(chunks, from, to)
  local out = {}
  for _, c in ipairs(chunks) do
    local raw = c[RAW]
    local first, last = c[COL] + 1, c[COL] + #raw -- the columns the chunk stands in
    if last >= from and first <= (to or last) then
      if first >= from and last <= (to or last) then
        out[#out + 1] = c
      else
        local ntabs = select(2, raw:gsub("\t", ""))
        local width = ntabs > 0 and (#c[TEXT] - (#raw - ntabs)) / ntabs or 1
        --- How many bytes are drawn for the chunk's first `n`.
        local function drawn(n)
          return n + select(2, raw:sub(1, n):gsub("\t", "")) * (width - 1)
        end
        local i, j = math.max(from, first) - first + 1, math.min(to or last, last) - first + 1
        out[#out + 1] = slice(c, drawn(i - 1) + 1, drawn(j))
      end
    end
  end
  return out
end

--- A line's chunks without its indent, to continue the fold line after
--- ` ... `.
local function trimmed(chunks)
  while chunks[1] and chunks[1][TEXT]:match("^%s+$") do
    table.remove(chunks, 1)
  end
  if chunks[1] then
    chunks[1] = slice(chunks[1], #chunks[1][TEXT]:match("^%s*") + 1)
  end
  return chunks
end

--- The dots, after what the line built so far says: the blanks it ends
--- in are not part of that.
local function dots(chunks, text)
  while chunks[#chunks] and chunks[#chunks][TEXT]:match("^%s*$") do
    table.remove(chunks)
  end
  local last = chunks[#chunks]
  local kept = last and #last[TEXT]:gsub("%s+$", "")
  if last and kept < #last[TEXT] then
    chunks[#chunks] = slice(last, 1, kept)
  end
  chunks[#chunks + 1] = { text, "CreaseEllipsis" }
end

M.slice, M.between, M.trimmed, M.dots = slice, between, trimmed, dots
M.TEXT, M.GROUP, M.LNUM, M.COL, M.RAW, M.ALL_GROUPS, M.CLOSES = TEXT, GROUP, LNUM, COL, RAW, ALL_GROUPS, CLOSES

return M
