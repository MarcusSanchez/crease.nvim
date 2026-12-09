-- The diagnostics a fold hides, on its line: the underline of the worst
-- one under each piece of the fold line that stands for hidden text,
-- and the sources that have a diagnostic in a buffer, which the sign of
-- a closed fold asks for too (crease.signs).
local M = {}

local chunks_of = require("crease.line.chunks")
local TEXT, GROUP, LNUM, COL = chunks_of.TEXT, chunks_of.GROUP, chunks_of.LNUM, chunks_of.COL
local RAW, ALL_GROUPS = chunks_of.RAW, chunks_of.ALL_GROUPS

--- The sources that have a diagnostic in a buffer, each by its
--- namespace: asked for when they are wanted, until a diagnostic of the
--- buffer changes (M.diagnosed). A buffer none has one in asks nothing
--- of any mark. Where a source underlines is asked of it at every use:
--- it may come to underline with no word to anybody (its diagnostics
--- shown when Insert mode is left, a setting changed).
local sources = {} ---@type table<integer, integer[]>

--- The sources that have a diagnostic in a buffer: as kept, or asked
--- of Neovim and kept from here. (The very list that is kept: whoever
--- asks for it changes nothing in it.)
---@return integer[]
local function sources_of(buf)
  local mine = sources[buf]
  if not mine then
    local seen = {}
    mine = {}
    for _, diagnostic in ipairs(vim.diagnostic.get(buf)) do
      local source = diagnostic.namespace
      if source and not seen[source] then
        seen[source], mine[#mine + 1] = true, source
      end
    end
    sources[buf] = mine
  end
  return mine
end

--- The underlines of diagnostics, the worst kind first.
local kinds = {
  DiagnosticUnderlineError = 1,
  DiagnosticUnderlineWarn = 2,
  DiagnosticUnderlineInfo = 3,
  DiagnosticUnderlineHint = 4,
}

--- The underline of the worst diagnostic that is underlined in a stretch
--- of the buffer, from one place up to another (0-based; an end column
--- of -1 is the line's end): its group. A diagnostic that ends where the
--- stretch begins, or begins where it ends, is none of its own.
---@param stretch integer[] `{ row, col, end row, end col }`
---@return string?
local function underlined(buf, stretch)
  local row, col, end_row, end_col = stretch[1], stretch[2], stretch[3], stretch[4]
  local worst
  for _, source in ipairs(sources_of(buf)) do
    local space = vim.diagnostic.get_namespace(source).user_data.underline_ns
    local marks = space
        and vim.api.nvim_buf_get_extmarks(buf, space, { row, col }, { end_row, end_col }, {
          details = true,
          overlap = true,
        })
      or {}
    for _, mark in ipairs(marks) do
      local details = mark[4]
      local kind = kinds[details.hl_group]
      if kind and details.end_row and not (worst and kinds[worst] <= kind) then
        local ends_after = details.end_row > row or (details.end_row == row and details.end_col > col)
        local begins_before = mark[2] < end_row or (mark[2] == end_row and (end_col == -1 or mark[3] < end_col))
        if ends_after and begins_before then
          worst = details.hl_group
        end
      end
    end
  end
  return worst
end

--- The pieces of a fold line that stand for what is hidden, each with
--- the stretch of the buffer it stands for: a piece that is only drawn
--- (the dots; what a language draws of its own, as Go's `{ return err }`)
--- hides what lies between the piece with a place before it and the one
--- after it, or the fold's first place and its last where there is none.
---@param chunks crease.line.Chunk[]
---@return { [1]: integer, [2]: integer[] }[] the piece's index and its stretch
local function hides(first, last, chunks)
  local out = {}
  for index, c in ipairs(chunks) do
    if not c[LNUM] and c[TEXT]:find("%S") then
      local row, col, end_row, end_col = first - 1, 0, last - 1, -1
      for before = index - 1, 1, -1 do
        local b = chunks[before]
        if b[LNUM] then
          row, col = b[LNUM] - 1, b[COL] + #b[RAW]
          break
        end
      end
      for after = index + 1, #chunks do
        local a = chunks[after]
        if a[LNUM] then
          end_row, end_col = a[LNUM] - 1, a[COL]
          break
        end
      end
      if end_row > row or (end_row == row and (end_col == -1 or end_col > col)) then
        out[#out + 1] = { index, { row, col, end_row, end_col } }
      end
    end
  end
  return out
end

--- The fold line with a diagnostic's underline on each piece that hides
--- one: the underline of the worst that is underlined there, under the
--- piece's own group (by its topmost group a piece is what it is), and
--- not under the blanks it begins or ends with. Returns the line, and
--- for each such piece its stretch and the underline found there, to see
--- later whether the line stands.
---@param chunks crease.line.Chunk[]
---@return crease.line.Chunk[] chunks
---@return { [1]: integer[], [2]: string? }[] hidden
local function with_diagnostics(buf, first, last, chunks)
  local hidden, under = {}, {}
  for _, h in ipairs(hides(first, last, chunks)) do
    local found = underlined(buf, h[2])
    hidden[#hidden + 1] = { h[2], found }
    under[h[1]] = found
  end
  if next(under) == nil then
    return chunks, hidden
  end
  local out = {}
  for index, c in ipairs(chunks) do
    local found = under[index]
    if found then
      local lead, text, trail = c[TEXT]:match("^(%s*)(.-)(%s*)$")
      if lead ~= "" then
        out[#out + 1] = { lead, c[GROUP] }
      end
      out[#out + 1] = { text, c[GROUP], nil, nil, nil, found .. " " .. (c[ALL_GROUPS] or c[GROUP]) }
      if trail ~= "" then
        out[#out + 1] = { trail, c[GROUP] }
      end
    else
      out[#out + 1] = c
    end
  end
  return out, hidden
end

--- A diagnostic of a buffer has changed: which sources have one in it
--- is asked again.
---@param ev? { buf: integer } the event, as an autocommand has it
function M.diagnosed(ev)
  if ev and ev.buf then
    sources[ev.buf] = nil
  else
    sources = {}
  end
end

M.sources_of = sources_of
M.underlined, M.with_diagnostics = underlined, with_diagnostics

return M
