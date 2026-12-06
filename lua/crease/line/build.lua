-- The fold line of a fold, built once and kept: handed out again as
-- long as nothing it was built from is another. The building itself is
-- crease.line.construct, and the underline of a diagnostic the fold
-- hides crease.line.diagnostics.
local M = {}

local colours = require("crease.line.colours")
local constructed = require("crease.line.construct").constructed
local diagnostics = require("crease.line.diagnostics")
local states = require("crease.ranges.state").states
local underlined, with_diagnostics = diagnostics.underlined, diagnostics.with_diagnostics

-- (`forget` asks its own module to have the sources of diagnostics asked
-- again; and the fold line's door asks here for it)
M.diagnosed = diagnostics.diagnosed

---@class crease.line.Kept the fold lines built for a buffer as it stands
---@field tick integer the buffer's changedtick
---@field levels table? the levels of the server's folds, the very table: an answer makes new folds and new levels with no change of text
---@field by string what colours the buffer (colours.by)
---@field filetype string its filetype: whose fold line it is, and whose parser
---@field tabstop integer how wide its tabs are drawn
---@field vartabstop string
---@field lines table<string, { chunks: crease.line.Chunk[], read: { [1]: integer, [2]: table[] }[], hidden: { [1]: integer[], [2]: string? }[] }> by "first:last"

local kept = {} ---@type table<integer, crease.line.Kept>

--- The fold line for lines first_lnum..last_lnum of the buffer (see
--- crease.line.construct). It is built once and handed out again, the very table, as
--- long as nothing it was built from is another: the buffer's text, its
--- folds, what colours it, and the extmarks on the lines it was coloured
--- from, which come and go with no change of text (a server's semantic
--- tokens) and are read again each time, as is the underline of the worst
--- diagnostic in what each run of dots hides; and its filetype and the
--- width of its tabs, which may be set with no event. Nobody changes a line
--- handed out. Colours and options that change with no word to the
--- buffer have the lines forgotten (M.forget).
---@return crease.line.Chunk[]
function M.build(buf, first_lnum, last_lnum)
  buf = buf == 0 and vim.api.nvim_get_current_buf() or buf
  local st = states[buf]
  local tick, levels = vim.api.nvim_buf_get_changedtick(buf), st and st.levels
  local by, filetype = colours.by(buf), vim.bo[buf].filetype
  local tabstop, vartabstop = vim.bo[buf].tabstop, vim.bo[buf].vartabstop
  local k = kept[buf]
  local stood = k and k.tick == tick and k.levels == levels and k.by == by and k.filetype == filetype
  if not (stood and k.tabstop == tabstop and k.vartabstop == vartabstop) then
    k = { tick = tick, levels = levels, by = by, filetype = filetype, lines = {} }
    k.tabstop, k.vartabstop = tabstop, vartabstop
    kept[buf] = k
  end
  local key = first_lnum .. ":" .. last_lnum
  local line = k.lines[key]
  if line then
    local stands = true
    for _, read in ipairs(line.read) do
      if not colours.same_marks(read[2], colours.marks_on(buf, read[1])) then
        stands = false
        break
      end
    end
    if stands then
      for _, h in ipairs(line.hidden) do
        if underlined(buf, h[1]) ~= h[2] then
          stands = false
          break
        end
      end
    end
    if stands then
      return line.chunks
    end
  end
  local chunks, read = constructed(buf, first_lnum, last_lnum)
  -- (a line coloured twice for one fold line is read once to see it stands)
  local once, seen = {}, {}
  for _, r in ipairs(read) do
    if not seen[r[1]] then
      seen[r[1]] = true
      once[#once + 1] = r
    end
  end
  local hidden
  chunks, hidden = with_diagnostics(buf, first_lnum, last_lnum, chunks)
  k.lines[key] = { chunks = chunks, read = once, hidden = hidden }
  return chunks
end

--- Forget the fold lines kept for a buffer, or for every buffer: what
--- they were built from has changed in a way the buffer does not say (a
--- colourscheme, an option). The sources that have a diagnostic there
--- are asked again with them.
function M.forget(buf)
  if buf then
    kept[buf] = nil
  else
    kept = {}
  end
  M.diagnosed(buf and { buf = buf } or nil)
end

return M
