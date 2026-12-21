-- The folds a window holds, as Vim keeps them: which are closed, closing
-- or opening one by its exact lines, and carrying the closed ones across
-- a rebuild of the window's folds. And a fold's lines as a key, and the
-- order of folds (M.key, M.by_start). Nothing here knows where folds
-- come from.
local M = {}

---@class crease.Fold 1-based lines, both included
---@field start integer
---@field stop integer

--- Folds that are open for the moment but count as closed (a search
--- visiting a match inside one; the folds a search's matches are shown
--- in), in any order. Whoever opens such folds sets this.
--- Set by the setup of crease.search.visit (to the `visiting` of
--- crease.search.unfold); called by `M.closed` and by crease.fold.make.
---@type (fun(win: integer): crease.Fold[])?
M.visiting = nil

--- Whether the closed fold the cursor has just been brought into is about
--- to be opened (by a search, for its visit): nobody is to settle the
--- cursor on that fold's line meanwhile. Whoever opens such folds sets
--- this.
--- Set by the setup of crease.search.visit; called by crease.caret.arrive.
---@type (fun(win: integer): boolean)?
M.opening = nil

--- Called by a fold command of the plugin's before it acts at the cursor,
--- and after: whoever keeps a caret on fold lines sets these, to give the
--- cursor back its place first (what is returned goes to the second), and
--- to give a fold that closed around the cursor its caret.
--- Both set by the setup of crease.caret; called by crease.fold.commands.
---@type (fun(): any)?
M.acting = nil
---@type fun(place: any)?
M.acted = nil

--- Told of a fold command of the plugin's that has acted at the cursor of
--- a window, with the key after its `z`. Whoever has folds open there for
--- the moment sets this: what the command did was done by hand.
--- Set by the setup of crease.search.unfold; called by crease.fold.commands.
---@type (fun(win: integer, key: string))?
M.handled = nil

--- Told of a fold command of Vim's own typed in a window (`z` and the key
--- after it), before it is carried out. Whoever has a place for the cursor
--- to act from sets this, and whoever reads the keys calls it.
--- Set by the setup of crease.caret; called by crease.reader, which
--- listens wherever this is set (the setup of crease.search.visit sees
--- to it).
---@type (fun(win: integer, key: string))?
M.fold_key = nil

--- Told of the same, for what such a command leaves closed: it asks no
--- region, and whoever puts its folds right sets this.
--- Set by the setup of crease.ranges (to the `read` of crease.fold.settle);
--- called by crease.reader, as the one above.
---@type (fun(win: integer, key: string))?
M.fold_read = nil

--- Told of a window in which the plugin has closed folds again that it
--- had opened for a while (for Insert mode, for Visual mode): later than
--- whoever works at Vim's idle moment has done its work. Whoever shows
--- something for a closed fold sets this.
--- Set by the setup of crease.signs; called by crease.caret.reveal.
---@type (fun(win: integer))?
M.reclosed = nil

--- A way to close a fold that no line reaches: one with no line of its
--- own, every line of it lying in a fold inside it (the chain of an if and
--- its else). Whoever makes such folds sets this: called in the fold's
--- window with its first and last line, it closes that fold and nothing
--- else, and says whether it did.
--- Set by the setup of crease.ranges (to the `reach` of
--- crease.ranges.windows); called by `close_exact`.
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

--- A fold's lines as one word, for a table of folds by their lines:
--- "start:stop".
---@param start integer
---@param stop integer
---@return string
function M.key(start, stop)
  return start .. ":" .. stop
end

--- The order of folds by their first line, and of those that begin on
--- one line the wider first: a fold before those inside it.
---@param a crease.Fold
---@param b crease.Fold
---@return boolean
function M.by_start(a, b)
  if a.start ~= b.start then
    return a.start < b.start
  end
  return a.stop > b.stop
end

--- Whether exactly these lines are a closed fold in the current window,
--- as Vim tells it: a fold is closed on the first of them, and ends on
--- the last. (One closed inside a closed fold is hidden by that one, and
--- with folding switched off Vim tells of none: see `seeing`.)
---@param start integer
---@param stop integer
---@return boolean
function M.is_closed(start, stop)
  return vim.fn.foldclosed(start) == start and vim.fn.foldclosedend(start) == stop
end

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
          set[M.key(s, e)] = true
          line = e + 1
        else
          line = line + 1
        end
      end
    end)
  end)
  return set
end

local close_exact, close_again

local DEEPEST = 20 -- how deep Vim nests an expression's folds: no fold is looked for deeper

--- Closed folds in the window, outermost first, counting the ones
--- `M.visiting` names as closed. With `deep`, the folds closed inside
--- them as well, each after the fold that holds it: a closed fold hides
--- what is closed inside it, so it is opened to look, and closed as it
--- was.
---@param deep? boolean
---@return crease.Fold[]
function M.closed(win, deep)
  local folds, listed = {}, {}
  local function add(start, stop)
    local key = M.key(start, stop)
    if not listed[key] then
      listed[key] = true
      folds[#folds + 1] = { start = start, stop = stop }
    end
  end
  -- the folds that count as closed: a fold before those inside it, and by
  -- its first line the outermost that begins there
  local counted, first_at = {}, {}
  for _, v in ipairs(M.visiting and M.visiting(win) or {}) do
    counted[#counted + 1] = v
  end
  table.sort(counted, M.by_start)
  for _, v in ipairs(counted) do
    first_at[v.start] = first_at[v.start] or v
  end
  local walk
  --- List what is closed inside the closed fold of these lines (by
  --- `walk`): it is opened to look, and closed as it was. (A fold of the
  --- very same lines may be closed inside it, and one inside that: each is
  --- opened, and closed again after.)
  local function look_inside(start, stop)
    local opened = 0
    repeat
      vim.cmd(("silent! %dfoldopen"):format(start))
      opened = opened + 1
    until opened == DEEPEST or not M.is_closed(start, stop)
    if not M.is_closed(start, stop) then
      walk(start, stop)
    end
    for _ = 1, opened do
      close_again(start, stop)
    end
  end
  function walk(first, last, top)
    local line = first
    while line <= last do
      local start = vim.fn.foldclosed(line)
      local v = top and first_at[line] or nil
      -- (a closed fold on the line that is the one that counts, or holds
      -- it: closed in fact. One inside it, beginning on its line, hides
      -- nothing of it: it counts, and that one is found inside it)
      if v and start ~= -1 and vim.fn.foldclosedend(line) >= v.stop then
        v = nil
      end
      if start ~= -1 and not v then
        local stop = vim.fn.foldclosedend(line)
        add(start, stop)
        if deep then
          look_inside(start, stop)
        end
        line = stop + 1
      elseif v then
        for _, inner in ipairs(counted) do -- it, and those inside it that count
          if inner.start >= v.start and inner.stop <= v.stop then
            add(inner.start, inner.stop)
          end
        end
        if deep then
          -- (what is closed inside a fold that counts is in plain sight;
          -- the folds that count are open, or listed already)
          walk(v.start, v.stop)
        end
        line = v.stop + 1
      else
        line = line + 1
      end
    end
  end
  vim.api.nvim_win_call(win, function()
    seeing(function()
      walk(1, vim.fn.line("$"), true)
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
function close_exact(start, stop)
  if M.is_closed(start, stop) then
    return true
  end
  local l = start
  while l <= stop do
    local before, before_end = vim.fn.foldclosed(l), vim.fn.foldclosedend(l)
    vim.cmd(("silent! %dfoldclose"):format(l))
    local s, e = vim.fn.foldclosed(l), vim.fn.foldclosedend(l)
    if M.is_closed(start, stop) then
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
  return M.reach ~= nil and M.reach(start, stop) == true and M.is_closed(start, stop)
end

--- Close a fold again that was opened to look into it. Where a fold of
--- the very same lines is closed inside it, those lines read as closed
--- already, and Vim tells the two apart by nothing: closing at the first
--- line closes the fold around the closed one, which is it. (Were that a
--- fold of other lines, it is opened again.)
---@return boolean
function close_again(start, stop)
  if not M.is_closed(start, stop) then
    return close_exact(start, stop)
  end
  vim.cmd(("silent! %dfoldclose"):format(start))
  if M.is_closed(start, stop) then
    return true
  end
  vim.cmd(("silent! %dfoldopen"):format(start))
  return false
end

--- As above. In a window with folding switched off the fold is closed all
--- the same, to show when folding is switched on again.
---@return boolean
function M.close_exact(start, stop)
  return seeing(function()
    return close_exact(start, stop)
  end)
end

--- Open the fold spanning exactly start..stop in the current window, and
--- nothing that is closed inside it; false if no fold has exactly those
--- lines. Vim opens the closed fold at a line, whichever it is, and says
--- of an open fold neither that it is there nor where it ends: so the
--- fold is closed by its exact lines first (M.close_exact), and then
--- opened. One that is open already is open after it: true says that
--- its lines are a fold still.
---@return boolean
function M.open_exact(start, stop)
  if M.close_exact(start, stop) then
    vim.cmd(("silent! %dfoldopen"):format(start))
    return true
  end
  return false
end

--- The closed folds in every window showing the buffer, to put back after
--- its fold structure is rebuilt: the ones closed inside a closed one too.
---@param buf integer 0 for the current one
---@return table<integer, crease.Fold[]>
function M.snapshot(buf)
  buf = buf == 0 and vim.api.nvim_get_current_buf() or buf
  local out = {}
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    out[win] = M.closed(win, true)
  end
  return out
end

--- Close the folds of a list in the current window, each where there is
--- a fold of exactly its lines. The list has a fold before the ones
--- inside it, and they are closed the other way round: a fold is closed
--- while the one that holds it is open. A closed fold that hides one of
--- them is opened for it, and closed again at the end, whether it is of
--- the list or somebody else's. Of each fold it says whether it was
--- closed.
---@param list { start: integer, stop: integer }[]
---@return boolean[]
function M.close_all(list)
  return seeing(function()
    local opened, closed = {}, {}
    for index = #list, 1, -1 do
      local fold = list[index]
      for _ = 1, DEEPEST do
        local s, e = vim.fn.foldclosed(fold.start), vim.fn.foldclosedend(fold.start)
        -- (none; or the fold itself; or a closed one inside it that begins
        -- on its line, which hides nothing of it)
        if s == -1 or (s == fold.start and e <= fold.stop) then
          break
        end
        vim.cmd(("silent! %dfoldopen"):format(s))
        if vim.fn.foldclosed(fold.start) == s and vim.fn.foldclosedend(fold.start) == e then
          break -- it would not open
        end
        opened[#opened + 1] = { s, e }
      end
      closed[index] = close_exact(fold.start, fold.stop)
    end
    -- (With `close_exact`, and not with `close_again` as `look_inside`
    -- closes what it opened. A fold opened here may be closed again by
    -- now, the list naming its lines. `close_again` takes lines that read
    -- as closed for a fold of the same lines closed inside the one it is
    -- to close, and would close a fold of those very lines around it,
    -- which was open.)
    for index = #opened, 1, -1 do
      close_exact(opened[index][1], opened[index][2])
    end
    return closed
  end)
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
        M.close_all(folds)
      end)
    end
  end
end

return M
