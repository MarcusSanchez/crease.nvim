-- A caret on a closed fold, the way JetBrains has one.
--
-- Vim draws the cursor at the first column of a closed fold and gives
-- `h`/`l`/`w`/`b`/`e` the hidden first line to move over. Here, on a closed
-- fold, those motions (and `^` `_` `$`) walk the fold line as it's drawn,
-- `fn send( ... ) -> Result<(), Error> {`, one character at a time, and
-- the real cursor is placed on the buffer position that character stands
-- for (the fold's last line for `Result`), so hover, diagnostics and
-- go-to-definition act on what the caret is on. Stepping onto the ` ... `
-- opens the fold where the hidden text begins (where it ends, stepped
-- onto from the right); Vim's own word motions across it open the fold
-- and go on into the text, as JetBrains' do, while a motion that says so
-- skips over it. The caret is drawn by the fold line (crease.line); Vim's
-- own cursor stays in the first column.
--
-- Each part of it is a file, and asks only for those before it: what is
-- asked of a fold line's cells (crease.caret.cells), the copy of the
-- buffer the word motions run in (copy), the caret's record by window
-- (record), placing it (place), the dots stepped onto (dots), the motions
-- (motion), arriving on a fold (arrive), the folds over a place opened
-- and closed again (reveal), editing (edit), Insert and Visual mode
-- (modes), windows that float at the caret (float), the place a fold
-- command goes back to (home). Here: what the rest of the plugin and its
-- users ask of the caret, and setup() with its handlers.
local M = {}

local api = vim.api
local arriving = require("crease.caret.arrive")
local config = require("crease.config")
local edit = require("crease.caret.edit")
local float = require("crease.caret.float")
local folds = require("crease.window.folds")
local guard = require("crease.guard")
local home = require("crease.caret.home")
local line = require("crease.line")
local modes = require("crease.caret.modes")
local motion = require("crease.caret.motion")
local placing = require("crease.caret.place")
local record = require("crease.caret.record")
local the_cells = require("crease.caret.cells")
local arrive, caret_at_cursor = arriving.arrive, arriving.caret_at_cursor
local operator_began = edit.operator_began
local float_made = float.float_made
local opens, rest, settled, forget_places = home.opens, home.rest, home.settled, home.forget_places
local visual_ended, insert_enter, insert_leave = modes.visual_ended, modes.insert_enter, modes.insert_leave
local take_hor, give_hor = motion.take_hor, motion.give_hor
local place, show_cursor, show_or_hide_cursor = placing.place, placing.show_cursor, placing.show_or_hide_cursor
local states, dropped, homes = record.states, record.dropped, record.homes
local cells_of = the_cells.cells_of

-- What the plugin, its users and the commands of its keys ask for by the
-- caret's name. (Two of them are called by a string, and so by this
-- module's name, from the caret's own files: `reached`, in the keys the
-- motions run, and `again`, the 'operatorfunc' the editing sets.)
M.cell_at, M.active, M.hidden = record.cell_at, record.active, placing.hidden
M.motion, M.reached, M.plain = motion.motion, motion.reached, motion.plain
M.edit, M.again = edit.edit, edit.again
M.visual, M.offset = modes.visual, float.offset
M.home, M.refresh = home.home, home.refresh

--- A jump (flash's) to buffer position (lnum, col) on a closed fold's
--- line: the caret onto the cell standing for it, the fold kept closed.
function M.jump(win, lnum, col)
  api.nvim_win_set_cursor(win, { lnum, col })
  caret_at_cursor(win, api.nvim_win_get_buf(win))
end

--- The caret's record for a window, for tests: nil, or where it was
--- placed and the changedtick then (validated by cell_at()).
function M.state(win)
  return states[win]
end

--- A window of another width: a caret that was near its edge may be out
--- of view, and is placed anew on its cell, which scrolls the fold line
--- for it as when it went there. (The column a later j or k heads for
--- stays.)
local function resized()
  for _, win in ipairs(vim.v.event.windows or {}) do
    local st = states[win]
    if st and api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == st.buf then
      api.nvim_win_call(win, function()
        local start = vim.fn.foldclosed(api.nvim_win_get_cursor(win)[1])
        if start == st.start and M.cell_at(win, st.buf, start) then
          local stop = vim.fn.foldclosedend(start)
          local cells = cells_of(st.buf, start, stop)
          if cells[st.cell] then
            place(win, st.buf, start, stop, cells, st.cell, vim.fn.winsaveview().curswant)
          end
        end
      end)
    end
  end
end

--- What follows an event that may have moved the cursor or taken the
--- caret away: Vim's cursor is shown or hidden as the event leaves it;
--- after a move of the cursor the caret arrives on a closed fold the
--- cursor has come to, and the place a fold command acted from is seen
--- to; and when Vim is idle no such place waits any more.
local function caught_up(ev)
  show_or_hide_cursor(ev)
  if ev.event == "CursorMoved" then
    arrive()
    rest()
  elseif ev.event == "SafeState" then
    settled()
  end
end

function M.setup()
  local group = api.nvim_create_augroup("crease_caret", { clear = true })
  forget_places()
  folds.fold_key, folds.acting, folds.acted = nil, nil, nil
  if config.options.caret.enabled then
    folds.fold_key = function(win, key)
      if opens[key] and win == api.nvim_get_current_win() then
        M.home()
      end
    end
    folds.acting = function()
      M.home()
      local c = vim.fn.getcurpos()
      return { lnum = c[2], col = c[3] - 1, curswant = c[5] - 1 }
    end
    folds.acted = M.refresh
  end
  if not config.options.caret.enabled then
    -- switched off: the fold line draws no caret, Vim's cursor is its
    -- own again, and 'foldopen' has its `hor` back if it was taken
    line.caret = nil
    show_cursor()
    for win in pairs(states) do
      states[win] = nil
    end
    give_hor()
    return
  end
  line.caret = M.cell_at -- the fold line draws the caret
  if not config.options.caret.hide_cursor then
    show_cursor() -- (hidden before this setup(), by a caret that still shows)
  end
  take_hor()
  api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = guard.wrap("a closed window's caret forgotten", function(ev)
      states[tonumber(ev.match)] = nil
      dropped[tonumber(ev.match)] = nil
      homes[tonumber(ev.match)] = nil
    end),
  })
  api.nvim_create_autocmd("ModeChanged", {
    group = group,
    pattern = "*:no*",
    callback = guard.wrap("the cursor's place noted as an operator begins", operator_began),
  })
  api.nvim_create_autocmd("WinResized", {
    group = group,
    callback = guard.wrap("the caret placed anew in a window resized", resized),
  })
  if config.options.caret.floats then
    api.nvim_create_autocmd("WinNew", {
      group = group,
      callback = guard.wrap("a window that floats moved along with the caret", float_made),
    })
  end
  api.nvim_create_autocmd("InsertEnter", {
    group = group,
    callback = guard.wrap("the folds opened for Insert mode", insert_enter),
  })
  api.nvim_create_autocmd("InsertLeave", {
    group = group,
    callback = guard.wrap("the folds to be closed again after Insert mode", insert_leave),
  })
  -- (Visual mode, and Select mode it may turn into)
  api.nvim_create_autocmd("ModeChanged", {
    group = group,
    pattern = "[vVsS\x16\x13]*:*",
    callback = guard.wrap("the folds to be closed again after Visual mode", visual_ended),
  })
  -- (SafeState: a fold opened under the caret by a key that moves nothing,
  -- zo, fires none of the others. WinEnter: back in a window whose caret
  -- is still there, the cursor is hidden again.)
  local events =
    { "CursorMoved", "TextChanged", "InsertEnter", "WinLeave", "BufLeave", "ModeChanged", "SafeState", "WinEnter" }
  api.nvim_create_autocmd(events, {
    group = group,
    callback = guard.wrap("the caret kept up with the cursor", caught_up),
  })
end

return M
