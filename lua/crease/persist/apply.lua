-- The folds kept, closed again in a window: where a fold's text is now,
-- the closing itself, and the fold levels over where the folds lie, by
-- which a rebuild of the window's folds is told.
local M = {}

local folds = require("crease.window.folds")
local making = require("crease.fold.make")
local options = require("crease.window.options")
local typing = require("crease.ranges.state").typing

--- Call `fn` in the window, its folds and their levels to be seen whether
--- or not folding is switched on there.
local function in_window(win, fn)
  return vim.api.nvim_win_call(win, function()
    return folds.seeing(fn)
  end)
end

--- Whether the fold's text stands at this line now. (The same text by its
--- hash, made as `fold_entry` of crease.persist.file makes it.)
---@param fold crease.persist.Fold
---@param lines string[]
---@param at integer
---@return boolean
local function stands(fold, lines, at)
  local last = at + fold.stop - fold.start
  return at >= 1 and last <= #lines and vim.fn.sha256(table.concat(lines, "\n", at, last)) == fold.hash
end

--- Where the fold's text now lives: its saved lines if unchanged, else the
--- first place the same text occurs, else nil.
---@param fold crease.persist.Fold
---@param lines string[]
---@return integer? start
local function locate(fold, lines)
  if stands(fold, lines, fold.start) then
    return fold.start
  end
  for at, text in ipairs(lines) do
    if text == fold.head and stands(fold, lines, at) then
      return at
    end
  end
end

--- Where each of the folds kept lies now: its first line by its place in
--- the list, nothing for one that is not found. A fold kept inside another
--- is looked for where that one was found, as far from its first line as
--- it was, and nowhere else: text like its own may stand in many places (a
--- short block that many functions have), and the first of them is not
--- it. Where the fold around it is not found, it is not found either: its
--- own old lines may hold another such block by now. One that no other
--- holds (one that only begins inside another too) is found as `locate`
--- finds it.
---@param saved crease.persist.Fold[]
---@return table<integer, integer>
local function locate_all(saved, lines)
  local order = {} ---@type integer[] places in the list, a fold before those inside it
  for i in ipairs(saved) do
    order[i] = i
  end
  table.sort(order, function(a, b)
    local x, y = saved[a], saved[b]
    -- (a list of folds kept may name the same lines twice, and the sort
    -- keeps no order of its own: those by their place in the list)
    if x.start == y.start and x.stop == y.stop then
      return a < b
    end
    return folds.by_start(x, y)
  end)
  local where, around = {}, {} ---@type table<integer, integer>, integer[]
  for _, i in ipairs(order) do
    local fold = saved[i]
    while #around > 0 and fold.start > saved[around[#around]].stop do
      table.remove(around)
    end
    local holder = around[#around]
    if not (holder and fold.stop <= saved[holder].stop) then
      where[i] = locate(fold, lines)
    elseif where[holder] then
      local to = fold.start + where[holder] - saved[holder].start
      where[i] = stands(fold, lines, to) and to or nil
    end
    around[#around + 1] = i
  end
  return where
end

--- Whether a closed fold may be opened in the window: to look into it,
--- or to close a fold kept that it hides. Not while text is typed, nor in
--- a window that does not fold the plugin's way: the plugin closes a fold
--- with no line of its own by `reach` of crease.ranges.windows, which does
--- nothing while text is typed and is sure of its effect in the plugin's
--- own windows alone. One opened there may not close again.
---@param win integer
---@return boolean
local function may_open(win)
  return not typing() and options.ours(win)
end

--- Close the fold of exactly these lines in the window, which is the
--- current one, and say whether it was closed. A closed fold that hides
--- it is opened for that, and closed again after: a fold kept may lie
--- inside one that is closed before it can be. Where none may be opened
--- (`may_open`), a fold kept that a closed fold hides waits.
---@param win integer
---@param start integer
---@param stop integer
---@return boolean
local function close_kept(win, start, stop)
  if not may_open(win) then
    return folds.close_exact(start, stop)
  end
  return folds.close_all({ { start = start, stop = stop } })[1]
end

--- Apply the saved folds that can be applied now; `applied[i]` records the
--- ones that found their fold. With `only_pending`, skip those already
--- applied once (the user may have opened them since). Every fold closed
--- here is closed once more at the end: see there.
---@param saved crease.persist.Fold[]
---@param applied? table<integer, boolean>
---@param only_pending? boolean
local function apply(buf, win, saved, applied, only_pending)
  local where = locate_all(saved, vim.api.nvim_buf_get_lines(buf, 0, -1, false))
  applied = applied or {}
  in_window(win, function()
    local closed = {} ---@type crease.Fold[] the folds closed here
    for i, fold in ipairs(saved) do
      if not (only_pending and applied[i]) then
        local at = where[i]
        if at then
          local start, stop = at, at + fold.stop - fold.start
          -- a server fold first claims the rows it shares with a neighbour
          local s, e = making.fold(buf, win, start - 1, stop - 1)
          if s then
            start, stop = s, e
          end
          if vim.fn.foldlevel(start) > 0 and close_kept(win, start, stop) then
            applied[i] = true
            closed[#closed + 1] = { start = start, stop = stop }
          end
        end
      end
    end
    -- A fold that claims its shared rows (`making.fold`) has Vim work the
    -- folds there out again, and a fold closed earlier in this loop that
    -- lies inside a closed fold by then comes out of that open: every fold
    -- closed here is closed once more. (One that a later claim has changed
    -- is no fold of those lines any more, and is left: `close_kept` says
    -- false.)
    for _, fold in ipairs(closed) do
      close_kept(win, fold.start, fold.stop)
    end
  end)
end

--- The fold levels over every line a saved fold would cover, as one string.
--- Changes only when the window's fold structure is (re)built.
---@param saved crease.persist.Fold[]
local function signature(buf, win, saved)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local where = locate_all(saved, lines)
  local parts = {}
  in_window(win, function()
    for i, fold in ipairs(saved) do
      local at = where[i]
      if at then
        for l = at, math.min(at + fold.stop - fold.start, #lines) do
          parts[#parts + 1] = vim.fn.foldlevel(l)
        end
      end
      parts[#parts + 1] = "|"
    end
  end)
  return table.concat(parts, ",")
end

M.locate_all, M.apply, M.signature, M.may_open = locate_all, apply, signature, may_open

return M
