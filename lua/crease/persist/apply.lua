-- The folds kept, closed again in a window: where a fold's text is now,
-- the closing itself, and the fold levels over where the folds lie, by
-- which a rebuild of the window's folds is told.
local M = {}

local folds = require("crease.window.folds")
local making = require("crease.fold.make")
local typing = require("crease.ranges.state").typing

--- Call `fn` in the window, its folds and their levels to be seen whether
--- or not folding is switched on there.
local function in_window(win, fn)
  return vim.api.nvim_win_call(win, function()
    return folds.seeing(fn)
  end)
end

--- Where the fold's text now lives: its saved lines if unchanged, else the
--- first place the same text occurs, else nil. (The same text by its
--- hash, made as `fold_entry` of crease.persist.file makes it.)
---@param fold crease.persist.Fold
---@return integer? start
local function locate(fold, lines)
  local span = fold.stop - fold.start
  local function matches(at)
    if at < 1 or at + span > #lines then
      return false
    end
    return vim.fn.sha256(table.concat(lines, "\n", at, at + span)) == fold.hash
  end
  if matches(fold.start) then
    return fold.start
  end
  for at, text in ipairs(lines) do
    if text == fold.head and matches(at) then
      return at
    end
  end
end

--- Close the fold of exactly these lines in the current window, and say
--- whether there is one. A closed fold that hides it is opened for that,
--- and closed again after: a fold kept may lie inside one that is closed
--- before it can be. (Not while text is typed: a fold with no line of its
--- own, opened then, would not close again before the typing ends.)
---@return boolean
local function close_kept(start, stop)
  if typing() then
    return folds.close_exact(start, stop)
  end
  return folds.close_all({ { start = start, stop = stop } })[1]
end

--- Apply the saved folds that can be applied now; `applied[i]` records the
--- ones that found their fold. With `only_pending`, skip those already
--- applied once (the user may have opened them since).
---@param saved crease.persist.Fold[]
---@param applied? table<integer, boolean>
local function apply(buf, win, saved, applied, only_pending)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  applied = applied or {}
  in_window(win, function()
    local closed = {} ---@type { [1]: integer, [2]: integer }[] the folds closed here, by their lines
    for i, fold in ipairs(saved) do
      if not (only_pending and applied[i]) then
        local at = locate(fold, lines)
        if at then
          local start, stop = at, at + fold.stop - fold.start
          -- a server fold first claims the rows it shares with a neighbour
          local s, e = making.fold(buf, win, start - 1, stop - 1)
          if s then
            start, stop = s, e
          end
          if vim.fn.foldlevel(start) > 0 and close_kept(start, stop) then
            applied[i] = true
            closed[#closed + 1] = { start, stop }
          end
        end
      end
    end
    -- A fold that claims its shared rows has the folds there worked out
    -- again, and one closed before it that lies inside a closed fold by
    -- then comes out of that open: each is closed once more. (One whose
    -- lines have changed since is no fold of those lines any more, and is
    -- left.)
    for _, fold in ipairs(closed) do
      close_kept(fold[1], fold[2])
    end
  end)
end

--- The fold levels over every line a saved fold would cover, as one string.
--- Changes only when the window's fold structure is (re)built.
---@param saved crease.persist.Fold[]
local function signature(buf, win, saved)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local parts = {}
  in_window(win, function()
    for _, fold in ipairs(saved) do
      local at = locate(fold, lines)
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

M.locate, M.apply, M.signature = locate, apply, signature

return M
