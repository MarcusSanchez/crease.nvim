-- Insert and Visual mode begun on a closed fold. Insert mode opens the
-- folds under the cursor (Vim does, on entering it), and v opens them to
-- show the selection; what the caret was on closes again when that mode
-- ends, with the caret back where the cursor is. The folds are opened
-- one level at a time so each is known and can be put back exactly,
-- innermost first. The cursor's line stays on its row of the window both
-- times, the window scrolled for it: the text under the eye does not
-- move down as the fold opens.
local M = {}

local api = vim.api
local arriving = require("crease.caret.arrive")
local guard = require("crease.guard")
local ranges = require("crease.ranges")
local record = require("crease.caret.record")
local revealing = require("crease.caret.reveal")
local caret_at_cursor = arriving.caret_at_cursor
local active = record.active
local marks, close_again, reveal_in_place = revealing.marks, revealing.close_again, revealing.reveal_in_place
local row_of, to_row = revealing.row_of, revealing.to_row

--- The folds opened for a mode, by window, to close again when it ends.
local reclose = {} ---@type table<integer, crease.caret.Reclose> after insert mode
local reclose_visual = {} ---@type table<integer, crease.caret.Reclose> after visual mode

--- Take the marks of the folds opened off the buffer.
---@param r crease.caret.Reclose
local function unmark(r)
  if api.nvim_buf_is_valid(r.buf) then
    for _, f in ipairs(r.folds) do
      api.nvim_buf_del_extmark(r.buf, marks, f[3])
      api.nvim_buf_del_extmark(r.buf, marks, f[4])
    end
  end
end

--- Close the folds again once Vim is idle: the keys a mapping still has
--- queued (an Esc mapped to stay where it is jumps to the `^ mark, and
--- 'foldopen' has "mark") would reopen them if closed right away. Where a
--- server folds the buffer and the text has changed, the folds there are
--- then are a guess until the server has answered for the new text (a
--- line added after a fold's last is taken into it): they are closed
--- once more, by their marks, when the folds are rebuilt from the answer.
local function reclose_later(win, buf, r)
  local function here()
    return api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == buf
  end
  api.nvim_create_autocmd("SafeState", {
    once = true,
    callback = guard.wrap("the folds closed again after a mode", function()
      if not here() then
        return unmark(r)
      end
      local again = ranges.has(buf) and api.nvim_buf_get_changedtick(buf) ~= r.tick
      local row = row_of(win)
      close_again(win, buf, r, again)
      -- (the window before the caret: placing the caret has the screen
      -- drawn at once, and the window is to be where it stays by then)
      to_row(win, row)
      caret_at_cursor(win, buf)
      if not again then
        return
      end
      local id = api.nvim_create_autocmd("User", {
        pattern = "CreaseFolded",
        callback = guard.wrap("the folds closed once more after a server's answer", function(ev)
          if ev.data.buf ~= buf then
            return
          end
          -- (nothing is scrolled here: the fold line is where it was put)
          if here() then
            close_again(win, buf, r)
            caret_at_cursor(win, buf)
          end
          return true -- (once)
        end),
      })
      -- (no answer that changes the folds: the marks are not kept for ever)
      local taken_off = guard.wrap("the marks of folds opened for a mode taken off", function()
        if pcall(api.nvim_del_autocmd, id) then
          unmark(r)
        end
      end)
      vim.defer_fn(taken_off, 3000)
    end),
  })
end

--- v on a closed fold: the folds hiding the cursor's line open (the
--- caret's character is where the selection starts) and visual mode
--- starts there, since a selection can't be drawn on a fold line. The
--- folds close again when visual mode ends (`viwy` is a blink).
local function visual()
  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  if active(win) then
    reclose_visual[win] = reveal_in_place(win, buf)
  end
  vim.cmd("normal! v")
end

--- The same as a key runs it: a fault of the plugin's own in it is kept
--- and said once, and the key fails as a key of Vim's fails.
function M.visual()
  guard.key("Visual mode begun from the caret", visual)
end

--- Visual mode ended: back in normal mode the folds close again; into
--- insert mode (`c`) they close when that ends.
local function visual_ended()
  local win = api.nvim_get_current_win()
  local r = reclose_visual[win]
  if not r then
    return
  end
  local mode = api.nvim_get_mode().mode
  if mode:match("^i") then
    reclose_visual[win] = nil
    reclose[win] = r
  elseif mode:match("^n") then
    reclose_visual[win] = nil
    reclose_later(win, api.nvim_get_current_buf(), r)
  end
end

--- Entering insert mode on a closed fold: the folds at the cursor open
--- here, level by level, before Vim opens them all at once.
local function insert_enter()
  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  if active(win) then
    reclose[win] = reveal_in_place(win, buf) or reclose[win]
  end
end

local function insert_leave()
  if api.nvim_get_mode().mode:find("^ni") then
    return -- (CTRL-O: one command, and the insert goes on)
  end
  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  local r = reclose[win]
  reclose[win] = nil
  if r and r.buf == buf then
    reclose_later(win, buf, r)
  end
end

M.visual_ended, M.insert_enter, M.insert_leave = visual_ended, insert_enter, insert_leave

return M
