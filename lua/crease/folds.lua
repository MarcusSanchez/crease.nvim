-- The folds a window holds, as Vim keeps them: which are closed, closing
-- one by its exact lines, and carrying the closed ones across a rebuild of
-- the window's folds. Nothing here knows where folds come from.
local M = {}

---@class crease.Fold 1-based lines, both included
---@field start integer
---@field stop integer

--- Folds that are open for the moment but count as closed (a search
--- visiting a match inside one), outermost first. Whoever opens such folds
--- sets this.
---@type (fun(win: integer): crease.Fold[])?
M.visiting = nil

--- Whether the closed fold the cursor has just been brought into is about
--- to be opened (by a search, for its visit): nobody is to settle the
--- cursor on that fold's line meanwhile. Whoever opens such folds sets
--- this.
---@type (fun(win: integer): boolean)?
M.opening = nil

--- Called by a fold command of the plugin's before it acts at the cursor,
--- and after: whoever keeps a caret on fold lines sets these, to give the
--- cursor back its place first (what is returned goes to the second), and
--- to give a fold that closed around the cursor its caret.
---@type (fun(): any)?
M.acting = nil
---@type fun(place: any)?
M.acted = nil

--- Told of a fold command of Vim's own typed in a window (`z` and the key
--- after it), before it is carried out. Whoever has a place for the cursor
--- to act from sets this, and whoever reads the keys calls it.
---@type (fun(win: integer, key: string))?
M.fold_key = nil

--- A way to close a fold that no line reaches: one with no line of its
--- own, every line of it lying in a fold inside it (the chain of an if and
--- its else). Whoever makes such folds sets this: called in the fold's
--- window with its first and last line, it closes that fold and nothing
--- else, and says whether it did.
---@type (fun(start: integer, stop: integer): boolean)?
M.reach = nil

--- Call `fn` in the current window with folding switched on. With
--- 'nofoldenable' (`zn`) Vim keeps which folds are closed and reports none
--- of them, nor any line's fold level: nothing could be read, and a fold
--- closed could not be told from one that was not. The option is put back.
local function seeing(fn)
  if vim.wo.foldenable then
    return fn()
  end
  vim.cmd("noautocmd setlocal foldenable")
  local ok, result = pcall(fn)
  vim.cmd("noautocmd setlocal nofoldenable")
  if not ok then
    error(result, 0)
  end
  return result
end

M.seeing = seeing

--- The closed folds in a window, as "start:stop" keys. (Closed as Vim
--- keeps them: in a window with folding switched off too.)
---@return table<string, true>
function M.closed_set(win)
  local set = {}
  vim.api.nvim_win_call(win, function()
    seeing(function()
      local line, last = 1, vim.fn.line("$")
      while line <= last do
        local s = vim.fn.foldclosed(line)
        if s ~= -1 then
          local e = vim.fn.foldclosedend(line)
          set[s .. ":" .. e] = true
          line = e + 1
        else
          line = line + 1
        end
      end
    end)
  end)
  return set
end

--- Closed folds in the window, outermost first, counting the ones
--- `M.visiting` names as closed.
---@return crease.Fold[]
function M.closed(win)
  local folds = {}
  vim.api.nvim_win_call(win, function()
    seeing(function()
      local visiting = M.visiting and M.visiting(win) or {} -- outermost first
      local last, line = vim.fn.line("$"), 1
      while line <= last do
        local start = vim.fn.foldclosed(line)
        if start ~= -1 then
          folds[#folds + 1] = { start = start, stop = vim.fn.foldclosedend(line) }
          line = vim.fn.foldclosedend(line) + 1
        elseif visiting[1] and line == visiting[1].start then
          for _, v in ipairs(visiting) do -- the inner ones opened with it
            folds[#folds + 1] = { start = v.start, stop = v.stop }
          end
          line = visiting[1].stop + 1
        else
          line = line + 1
        end
      end
    end)
  end)
  return folds
end

--- Close the fold spanning exactly start..stop in the current window,
--- closing nothing else; false if no fold has exactly those lines.
--- `foldclose` at a line closes the innermost open fold holding it (or
--- the parent of a closed one), so try each line of the target, undoing
--- a close that turned out to be some other fold. Which fold closed is
--- told by both its ends: the parent of a closed fold may start on the
--- same line. A fold none of whose lines is its own is left to `M.reach`.
---@return boolean
local function close_exact(start, stop)
  local function closed()
    return vim.fn.foldclosed(start) == start and vim.fn.foldclosedend(start) == stop
  end
  if closed() then
    return true
  end
  local l = start
  while l <= stop do
    local before, before_end = vim.fn.foldclosed(l), vim.fn.foldclosedend(l)
    vim.cmd(("silent! %dfoldclose"):format(l))
    local s, e = vim.fn.foldclosed(l), vim.fn.foldclosedend(l)
    if closed() then
      return true
    end
    if s == before and e == before_end then
      l = s == -1 and l + 1 or e + 1 -- nothing closed here: no fold holds this line
    else
      vim.cmd(("silent! %d,%dfoldopen"):format(l, l)) -- not it: undo
      if s < start or e > stop then
        return false -- the innermost open fold here is bigger: no such fold
      end
      l = e + 1
    end
  end
  return M.reach ~= nil and M.reach(start, stop) == true and closed()
end

--- As above. In a window with folding switched off the fold is closed all
--- the same, to show when folding is switched on again.
---@return boolean
function M.close_exact(start, stop)
  return seeing(function()
    return close_exact(start, stop)
  end)
end

--- The closed folds in every window showing the buffer, to put back after
--- its fold structure is rebuilt.
---@param buf integer 0 for the current one
---@return table<integer, crease.Fold[]>
function M.snapshot(buf)
  buf = buf == 0 and vim.api.nvim_get_current_buf() or buf
  local out = {}
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    out[win] = M.closed(win)
  end
  return out
end

--- Close again what `snapshot` found closed, where the new structure has
--- the same fold.
---@param buf integer 0 for the current one
---@param closed table<integer, crease.Fold[]>
function M.restore(buf, closed)
  buf = buf == 0 and vim.api.nvim_get_current_buf() or buf
  for win, folds in pairs(closed or {}) do
    if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf then
      vim.api.nvim_win_call(win, function()
        for _, fold in ipairs(folds) do
          M.close_exact(fold.start, fold.stop)
        end
      end)
    end
  end
end

return M
