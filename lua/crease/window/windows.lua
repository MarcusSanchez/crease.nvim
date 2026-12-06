-- The windows that show a buffer: having Vim work their folds out again
-- when the buffer's folds have changed, with what was closed kept closed
-- and what is new left open; and closing a fold no line of which is its
-- own.
local M = {}

local api = vim.api
local expr = require("crease.ranges.expr")
local folds = require("crease.window.folds")
local state = require("crease.ranges.state")
local states, relevel, typing = state.states, state.relevel, state.typing

--- Have Vim work a window's folds out again, every line. Neovim's own
--- function for this is not public. Should it go, or change, setting the
--- fold method again has Vim do the same work (7 ms on 5,000 lines,
--- either way).
---@param top? integer the rows to work out again, the last one not included; every row if not given
---@param bottom? integer
local function reevaluate(win, buf, top, bottom)
  if not pcall(vim._foldupdate, win, top or 0, bottom or api.nvim_buf_line_count(buf)) then
    api.nvim_win_call(win, function()
      vim.cmd("noautocmd setlocal foldmethod=expr")
    end)
  end
end

--- The folds Vim is about to be shown for the first time, by their lines.
---@return { [1]: integer, [2]: integer }[]
local function fresh_folds(st)
  local out = {}
  if not (st and st.ranges and st.levels) then
    return out
  end
  -- (who has a shared row, as crease.ranges.levels deals them out)
  local ends, starts = {}, {}
  for _, r in ipairs(st.ranges) do
    ends[r.e], starts[r.s] = true, true
  end
  for _, r in ipairs(st.ranges) do
    if r.fresh then
      local s, e = r.s, r.e
      if starts[e] and st.owners[e] == "start" then
        e = e - 1
      end
      if ends[s] and st.owners[s] ~= "start" then
        s = s + 1
      end
      if e > s then
        out[#out + 1] = { s + 1, e + 1 }
      end
    end
  end
  return out
end

--- In the current window, between two lines: open the folds that are new
--- (`fresh`) where they lie inside a closed fold. Vim makes a new fold
--- closed there, as it does wherever another fold is closed, and a closed
--- fold hides what is closed inside it: the fold that holds one is opened,
--- seen to, and closed as it was.
local function open_fresh(fresh, first, last)
  local line = first
  while line <= last do
    local s = vim.fn.foldclosed(line)
    if s == -1 then
      line = line + 1
    else
      local e = vim.fn.foldclosedend(line)
      local new, holds = false, false
      for _, f in ipairs(fresh) do
        if f[1] == s and f[2] == e then
          new = true
        elseif f[1] >= s and f[2] <= e then
          holds = true
        end
      end
      if not (new or holds) then
        line = e + 1
      else
        vim.cmd(("silent! %dfoldopen"):format(s))
        if vim.fn.foldclosed(s) == s and vim.fn.foldclosedend(s) == e then
          line = e + 1 -- it would not open
        elseif not new then
          open_fresh(fresh, s, e)
          folds.close_exact(s, e)
          line = e + 1
        end
        -- (a new fold stays open, and the same line is looked at again:
        -- what is inside it may be closed as well)
      end
    end
  end
end

--- Have Vim work a window's folds out again (see reevaluate), and leave
--- closed only what was closed before: Vim creates a fold that appears
--- after an edit *closed* whenever any other fold in the buffer is closed
--- (a plain Vim quirk: the auto-folded imports were enough), so anything
--- newly closed is opened again.
---@param top? integer the rows to work out again, the last one not included; every row if not given
---@param bottom? integer
local function worked_out(win, buf, top, bottom)
  local before = folds.closed_set(win)
  reevaluate(win, buf, top, bottom)
  api.nvim_win_call(win, function()
    for _ = 1, 10 do -- opening one may reveal another closed inside it
      local opened = false
      for key in pairs(folds.closed_set(win)) do
        if not before[key] then
          vim.cmd(("silent! %sfoldopen"):format(key:match("^(%d+):")))
          opened = true
        end
      end
      if not opened then
        break
      end
    end
    -- and the reverse: a fold that was closed and still spans the same
    -- lines comes out of it closed (worked out right after insert mode,
    -- it was re-created open)
    local after = folds.closed_set(win)
    for key in pairs(before) do
      if not after[key] then
        local s, e = key:match("^(%d+):(%d+)$")
        folds.close_exact(tonumber(s), tonumber(e))
      end
    end
  end)
end

--- Re-evaluate the folds in every window showing the buffer. Only what was
--- closed before stays closed (see worked_out).
---@param buf integer
local function foldupdate(buf)
  local fresh = fresh_folds(states[buf])
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    -- (a window that folds by an expression of its user's own is no
    -- business of this: its folds are not made of the buffer's levels)
    if expr.folds(win) then
      worked_out(win, buf)
      api.nvim_win_call(win, function()
        -- (not at fold level 0, where every fold is to be closed: `zM`)
        if #fresh > 0 and vim.wo.foldlevel > 0 and next(folds.closed_set(win)) then
          open_fresh(fresh, 1, api.nvim_buf_line_count(buf))
        end
      end)
    end
  end
end

--- Close a fold that has no line of its own, in the current window: the
--- chain of an if and its else, every line of which lies in a branch.
--- `foldclose` closes the innermost open fold at a line, so no line gets to
--- the chain. For a moment the chain is given its last line: Vim is told
--- that line lies one fold less deep (or, where the line is marked as an
--- end, that the deeper folds end a line higher), the chain is closed by
--- it, and the line goes back to the branch it belongs to. What is open or closed
--- inside the chain stays as it was. (Closing a branch first and then its
--- parent would do too, and leave that branch closed inside.)
---@param start integer 1-based
---@param stop integer
---@return boolean
local function reach(start, stop)
  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  local st = states[buf]
  if not (st and st.levels) or typing() or vim.wo.foldmethod ~= "expr" then
    return false
  end
  if st.moved then
    relevel(st)
  end
  -- is it a fold at all, and how deep
  local depth, found = 0, false
  for _, r in ipairs(state.resolved(st)) do
    if r.s <= start - 1 and r.e >= stop - 1 then
      depth = depth + 1
      found = found or (r.s == start - 1 and r.e == stop - 1)
    end
  end
  if not found then
    return false
  end
  local was, was_end = vim.fn.foldclosed(stop), vim.fn.foldclosedend(stop)
  local real, above = st.levels[stop - 1], st.levels[stop - 2]
  if real[2] == "<" and above then
    -- (the last line is marked as the end of folds that the line after
    -- it would else go on with: the mark stays, or Vim makes one fold of
    -- this one's parent and the fold under it, and what is closed there
    -- comes back open. The folds deeper than this one are ended a line
    -- higher instead.)
    st.levels[stop - 2] = { depth + 1, "<" }
  else
    st.levels[stop - 1] = { depth }
  end
  reevaluate(win, buf, start - 1, stop)
  vim.cmd(("silent! %dfoldclose"):format(stop))
  st.levels[stop - 1], st.levels[stop - 2] = real, above
  reevaluate(win, buf, start - 1, stop)
  local s, e = vim.fn.foldclosed(start), vim.fn.foldclosedend(start)
  if s == start and e == stop then
    return true
  elseif vim.fn.foldclosed(stop) ~= was or vim.fn.foldclosedend(stop) ~= was_end then
    vim.cmd(("silent! %dfoldopen"):format(stop)) -- something else closed: undo
  end
  return false
end

M.foldupdate, M.reach, M.worked_out, M.open_fresh = foldupdate, reach, worked_out, open_fresh

return M
