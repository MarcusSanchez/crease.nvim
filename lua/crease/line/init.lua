-- The fold line: a closed fold's first line coloured as when it is open
-- (treesitter captures or Vim's own syntax, whichever colours the buffer,
-- and whatever extmarks colour it: rainbow brackets, semantic tokens),
-- then ` ... ` and the closing bracket from its last
-- line, so a folded block reads `func main() { ... }`. The dots and that
-- bracket are only drawn: the real lines are untouched.
--
-- Every chunk of the line remembers the buffer position its text comes
-- from, so the line can be read as cells (M.cells): one for each character,
-- standing for a position in the buffer or for text that is only drawn.
local M = {}

--- The caret cell to draw in a fold line, if any: (win, buf, first line)
--- -> cell index, and the column to draw the line from where the window
--- does not scroll it into view by itself. Set by whoever keeps a caret
--- on fold lines.
--- Set by the setup of crease.caret (to its `cell_at`); called by `M.text`.
---@type fun(win: integer, buf: integer, start: integer): integer?, integer?
M.caret = nil

--- Set to a function returning labels to draw over a fold line's cells
--- (`{ [cell] = { text, highlight } }`, a cell one past the end allowed):
--- jump labels, for one.
--- Set by crease.integrations.flash, in its setup or once flash is
--- loaded; called by `M.text`.
---@type (fun(win: integer, buf: integer, start: integer): table<integer, string[]>?)?
M.labels = nil

local build = require("crease.line.build")
local draw = require("crease.line.draw")
local guard = require("crease.guard")
local settling = require("crease.fold.settle")
local tree = require("crease.line.tree")
local unparsed = tree.unparsed

M.build, M.forget, M.cells, M.render = build.build, build.forget, draw.cells, draw.render
M.diagnosed = build.diagnosed

local text_set ---@type table? what `CreaseText` was last set to here

--- The plugin's own highlight groups: `CreaseEllipsis` for what is drawn
--- and not in the buffer where it stands (the dots, the closer, the
--- bracket a fold hides behind), `CreaseCaret` for the caret, and
--- `CreaseText` for text that nothing colours: it is drawn as in an open
--- line, in the colour of ordinary text, on the fold's background.
--- (`Folded` has a colour of its own for text, a comment's grey in
--- Neovim's colours: a name no syntax group colours would be dimmer
--- closed than open, and dimmer than the keywords beside it.)
local function highlights()
  vim.api.nvim_set_hl(0, "CreaseEllipsis", { link = "Comment", default = true })
  vim.api.nvim_set_hl(0, "CreaseCaret", { reverse = true, default = true })
  -- ordinary text's colour is worked out, not linked to (a link to Normal
  -- would bring Normal's background with it): so it is worked out again
  -- whenever this is run, unless the group is somebody else's by now.
  -- (Not set as a default: Vim puts a default link back when a
  -- colourscheme clears the groups, and it would then pass for a choice.)
  local now = vim.api.nvim_get_hl(0, { name = "CreaseText" })
  if next(now) == nil or vim.deep_equal(now, text_set) then
    local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
    -- (ordinary text in the terminal's own colour: no colour to name)
    text_set = (normal.fg or normal.ctermfg) and { fg = normal.fg, ctermfg = normal.ctermfg } or { link = "Folded" }
    vim.api.nvim_set_hl(0, "CreaseText", text_set)
  end
end

--- Define the groups, now and after every change of colourscheme (which
--- clears them). A colourscheme's or a user's own definition stands.
function M.setup()
  highlights()
  M.forget() -- (what a language's fold line is may be another now)
  local group = vim.api.nvim_create_augroup("crease_line", { clear = true })
  -- (which groups set a colour is another matter after either: every
  -- fold line kept is forgotten)
  local function recoloured()
    highlights()
    M.forget()
  end
  vim.api.nvim_create_autocmd("ColorScheme", {
    group = group,
    callback = guard.wrap("the fold line's colours after a colourscheme", recoloured),
  })
  -- (Neovim's own colours follow 'background', and load no colourscheme for it)
  vim.api.nvim_create_autocmd("OptionSet", {
    group = group,
    pattern = "background",
    callback = guard.wrap("the fold line's colours after 'background' is set", recoloured),
  })
  -- (how wide some characters are drawn, in every buffer: either changes
  -- a fold line with no change of the text)
  vim.api.nvim_create_autocmd("OptionSet", {
    group = group,
    pattern = { "ambiwidth", "emoji" },
    callback = guard.wrap("the fold lines forgotten as the width of characters is set", function()
      M.forget()
    end),
  })
  -- (a source of diagnostics may have its first one in the buffer, or its
  -- last. The sign of a closed fold leans on this handler too, and on its
  -- running before the sign's own: crease.signs)
  vim.api.nvim_create_autocmd("DiagnosticChanged", {
    group = group,
    callback = guard.wrap("a fold line's diagnostics", M.diagnosed),
  })
  -- (a parser may have been installed since: a file read again is asked
  -- again, and its fold lines are built again)
  vim.api.nvim_create_autocmd({ "FileType", "BufWipeout" }, {
    group = group,
    callback = guard.wrap("a buffer's fold lines forgotten at its filetype or its end", function(ev)
      unparsed[ev.buf] = nil
      M.forget(ev.buf)
    end),
  })
end

--- 'foldtext': the fold line of the fold being drawn, with the caret
--- where the `caret` hook says there is one in this window, scrolled
--- sideways as far as the window is, or drawn from the column the hook
--- names.
function M.text()
  local buf, win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  local chunks = M.build(buf, vim.v.foldstart, vim.v.foldend)
  -- (lines that are what is left of a region, closed by a command of
  -- Vim's own: put right by region, a moment later)
  settling.leftover(win, buf, vim.v.foldstart, vim.v.foldend)
  local cell, shift ---@type integer?, integer?
  if M.caret then
    cell, shift = M.caret(win, buf, vim.v.foldstart)
  end
  local drawn = M.render(
    chunks,
    cell,
    vim.fn.winsaveview().leftcol + (shift or 0),
    M.labels and M.labels(win, buf, vim.v.foldstart) or nil
  )
  -- Vim fills the rest of the row with a character of its own, a dot
  -- unless 'fillchars' names another. A line of code ends where it ends:
  -- the row is filled with blanks here, unless a fill was chosen.
  if not vim.o.fillchars:find("%f[%w]fold:") then
    drawn[#drawn + 1] = { string.rep(" ", vim.api.nvim_win_get_width(win)), "Folded" }
  end
  return drawn
end

return M
