-- A buffer's folds kept from here on: its state, made once, with a
-- listener on the buffer that moves the folds with their lines, has the
-- regions of a syntax tree read again a moment after the last change
-- where they fold the file by themselves, and keeps what is closed when
-- the file is read again.
local M = {}

--- How long after the last change the regions of a syntax tree are read
--- again, in milliseconds, where they fold a file by themselves, a server
--- or none.
M.pause = 120

local api = vim.api
local folds = require("crease.window.folds")
local guard = require("crease.guard")
local rebuild = require("crease.ranges.rebuild")
local server = require("crease.ranges.server")
local state = require("crease.ranges.state")
local states, apply = state.states, server.apply
local shift, reread = rebuild.shift, rebuild.reread

--- Whether every fold the server gave stands where it stood, in a text
--- that has been read again: its first line and its last as they were,
--- each on its row. (A line changed inside a fold moves no fold, and
--- neither do lines added below the last one.)
local function stands(buf, st)
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  for _, r in ipairs(st.ranges) do
    if not r.head or lines[r.s + 1] ~= r.head or lines[r.e + 1] ~= r.tail then
      return false
    end
  end
  return #st.ranges > 0
end

--- Where the regions of a buffer's syntax tree fold it by themselves
--- (`st.tree`), no answer is waited for after a change: the regions are
--- read again a moment after the last one, as an answer would come.
local function again(buf, st)
  if st.waiting then
    return -- (one wait at a time, however many changes come during it)
  end
  st.waiting = true
  local function wait(edits)
    local reread = guard.wrap("a buffer's folds read again after a change", function()
      if states[buf] ~= st then
        return
      elseif st.edits ~= edits then
        return wait(st.edits) -- changed again meanwhile: a moment after that change, then
      end
      st.waiting = nil
      if api.nvim_buf_is_loaded(buf) then
        apply(buf, st)
      end
    end)
    vim.defer_fn(reread, M.pause)
  end
  wait(st.edits)
end

--- A buffer's text was read again from its file: another text
--- altogether, unless its folds stand where they stood (`stands`).
--- Either way it counts as a change (`st.edits`); and where the folds do
--- not stand they are given up, what was closed kept for the server's
--- next answer (`reread`). The regions of a syntax tree that fold the
--- file by themselves are read again (`again`). Nothing is done for a
--- state that is the buffer's no more.
local function reloaded(buf, st)
  if states[buf] == st and st.levels and stands(buf, st) then
    -- the text there was, as far as its folds go: they are left as they
    -- are, closed ones closed, until the server has answered for the
    -- text there is
    st.edits = st.edits + 1
  elseif states[buf] == st then
    -- Vim still has the folds of the text there was, and which of
    -- them are closed. That is kept, to find them again in the
    -- server's folds of the text there is; and they are opened,
    -- since Vim would carry them across by their place, where
    -- other lines may be now. (Not in a window in diff mode: its
    -- folds are diff's. And with no folds of the server's in
    -- force, read again before it has answered for the last text,
    -- what was kept then stands.)
    if st.levels then
      local closed = folds.snapshot(buf)
      for win, list in pairs(closed) do
        if vim.wo[win].diff then
          closed[win] = nil
        else
          api.nvim_win_call(win, function()
            for _, fold in ipairs(list) do
              vim.cmd(("silent! %d,%dfoldopen!"):format(fold.start, fold.stop))
            end
          end)
        end
      end
      reread[buf] = { ranges = st.ranges, closed = closed }
    end
    st.ranges, st.levels, st.moved, st.owners, st.answers = nil, nil, nil, {}, {}
    st.edits = st.edits + 1
  end
  if states[buf] == st and st.tree then
    again(buf, st)
  end
end

--- A buffer's folds are kept from here on: its state, made once, which
--- moves with its lines.
---@return crease.State
local function kept(buf)
  if not states[buf] then
    local st = { owners = {}, answers = {}, edits = 0 }
    states[buf] = st
    api.nvim_buf_attach(buf, false, {
      on_bytes = guard.wrap("an edit's folds moved", function(_, _, _, start_row, start_col, _, old_row, _, _, new_row)
        if states[buf] ~= st then
          return true
        end
        st.edits = st.edits + 1
        -- the line the change starts in stays where it is if there is
        -- text before the change (not if that is only its indentation)
        local stays = start_col > 0
          and api.nvim_buf_get_text(buf, start_row, 0, start_row, start_col, {})[1]:find("%S") ~= nil
        shift(st, start_row, stays, old_row, new_row)
        if st.tree then
          again(buf, st)
        end
      end),
      on_reload = guard.wrap("a buffer's folds as its file is read again", function()
        reloaded(buf, st)
      end),
      on_detach = guard.wrap("a buffer's folds let go with the buffer", function()
        if states[buf] == st then
          states[buf] = nil
        end
      end),
    })
  end
  return states[buf]
end

M.kept = kept

return M
