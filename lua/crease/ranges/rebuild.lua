-- Rebuilding a buffer's folds when a server has answered or the text has
-- moved: now or once typing has ended, with what was closed kept, the
-- imports closed once, and the folds moved with their lines meanwhile.
local M = {}

local api = vim.api
local config = require("crease.config")
local expr = require("crease.ranges.expr")
local folds = require("crease.window.folds")
local guard = require("crease.guard")
local making = require("crease.fold.make")
local state = require("crease.ranges.state")
local windows = require("crease.ranges.windows")
local states, relevel, typing = state.states, state.relevel, state.typing
local foldupdate = windows.foldupdate

local autofold ---@type fun(buf: integer)

--- What was closed in a buffer when its last folding server left, and the
--- text it was closed in.
local gone = {} ---@type table<integer, { text: string, closed: table<integer, crease.Fold[]> }>

local function text_of(buf)
  return vim.fn.sha256(table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n"))
end

-- fold kinds closed when a file opens, as JetBrains collapses imports
local autofold_kinds = { imports = true }

--- What was closed in a buffer when its file was read again (changed on
--- disk), and the server's folds of the text there was: no event comes
--- before the text is replaced, and nothing else is left of it. (It was
--- opened there and then: Vim would have carried it across by its place,
--- where other lines may be now.)
local reread = {} ---@type table<integer, { ranges: crease.Range[], closed: table<integer, crease.Fold[]> }>

--- The range among `now` that is what a fold was among `before`: one with
--- the same first line and as many lines (or, for a kind that is closed
--- when a file opens, one of that kind: imports stay imports, whatever was
--- added to them). Where several are alike, the one in the same place among
--- them, if there are as many as there were: otherwise which is which
--- cannot be told, and there is none.
---@param before crease.Range[]
---@param now crease.Range[]
---@param fold crease.Fold
---@return crease.Range?
local function counterpart(before, now, fold)
  local was
  for _, r in ipairs(before) do
    if r.s + 1 == fold.start and r.e + 1 == fold.stop then
      was = r
      break
    end
  end
  if not (was and was.head) then
    return
  end
  local function alike(list)
    local found = {}
    for _, r in ipairs(list) do
      local same
      if was.kind and autofold_kinds[was.kind] then
        same = r.kind == was.kind
      else
        same = r.head == was.head and r.e - r.s == was.e - was.s
      end
      if same then
        found[#found + 1] = r
      end
    end
    table.sort(found, function(a, b)
      return a.s < b.s
    end)
    return found
  end
  local were, are = alike(before), alike(now)
  if #were ~= #are then
    return
  end
  for i, r in ipairs(were) do
    if r == was then
      return are[i]
    end
  end
end

--- Rebuild the buffer's folds. For a state's first answer (`first`), which
--- replaces treesitter's folds with the server's: keep what is closed
--- across the rebuild, say that it happened, for whoever has saved folds
--- that had no matching fold until now, and close the imports.
---@param buf integer
---@param first? crease.State
local function rebuild(buf, first)
  local closed, read
  -- (the server may have gone, or taken its answer back, while this waited)
  -- (nor is it a first answer's rebuild while no window has shown the
  -- buffer yet: that one comes when a window does)
  if first and states[buf] == first and first.ranges and not first.unshown then
    -- (a word before what is closed is read, for whoever closes folds of
    -- its own accord and may have some to put back first)
    api.nvim_exec_autocmds("User", { pattern = "CreaseRebuilding", modeline = false, data = { buf = buf } })
    closed = folds.snapshot(buf)
    -- a server that went and is back (restarted) with the text as it was:
    -- what was closed when it went is closed again
    local was = gone[buf]
    gone[buf] = nil
    if was and was.text == text_of(buf) then
      for win, list in pairs(was.closed) do
        closed[win] = vim.list_extend(closed[win] or {}, list)
      end
    end
    -- the file was read again: what was closed in the text there was is
    -- looked for in the folds of the text there is
    read, reread[buf] = reread[buf], nil
    if not first.levels then
      relevel(first) -- an answer that came while someone typed: its levels start now
    end
  end
  foldupdate(buf)
  local st = states[buf]
  for _, r in ipairs(st and st.levels and st.ranges or {}) do
    r.fresh = nil -- Vim has seen it now
  end
  if closed then
    folds.restore(buf, closed)
    for win, list in pairs(read and read.closed or {}) do
      if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == buf then
        api.nvim_win_call(win, function()
          local again = {}
          for _, fold in ipairs(list) do
            local r = counterpart(read.ranges, first.ranges, fold)
            if r then
              local s, e = making.fold(buf, win, r.s, r.e)
              if s then
                again[#again + 1] = { start = s, stop = e }
              end
            end
          end
          folds.close_all(again) -- (one inside another: the inner one first)
        end)
      end
    end
    api.nvim_exec_autocmds("User", { pattern = "CreaseRebuilt", modeline = false, data = { buf = buf } })
    autofold(buf)
  end
  -- (every rebuild, for whoever closed a fold of a text just changed and
  -- had only a guess at its lines until the server answered)
  api.nvim_exec_autocmds("User", { pattern = "CreaseFolded", modeline = false, data = { buf = buf } })
end

local waiting = {} ---@type table<integer, crease.State|true> buffers whose rebuild waits for typing to end; a state: for its first answer

--- Rebuild the buffer's folds: now, or once the typing has ended (by
--- <Esc>, CTRL-C or CTRL-O, in whichever buffer).
---@param buf integer
---@param first? crease.State the state whose first answer this is for
local function update(buf, first)
  if not typing() then
    return rebuild(buf, first)
  end
  waiting[buf] = first or true
  -- (one autocommand, however many are waiting: the group is cleared)
  api.nvim_create_autocmd("ModeChanged", {
    group = api.nvim_create_augroup("crease_rebuild", { clear = true }),
    callback = guard.wrap("the folds built again when typing ends", function()
      if typing() then
        return
      end
      local due = waiting
      waiting = {}
      for due_buf, state in pairs(due) do
        if api.nvim_buf_is_valid(due_buf) then
          rebuild(due_buf, state ~= true and state or nil)
        end
      end
      return true -- done: the autocommand goes
    end),
  })
end

--- Move the ranges with their lines when lines come or go, so that folds
--- do not jump while the server's next answer is on its way. The levels
--- are worked out again from the moved ranges when Vim next asks for one.
--- A change that starts inside a line, after text (`stays`: Enter at the
--- end of a line, a join), leaves that line where it is: the lines after
--- it are the ones that come or go.
local function shift(st, start_row, stays, old_rows, new_rows)
  local delta = new_rows - old_rows
  if delta == 0 then
    return
  end
  local changed = start_row -- the first row the change touched
  if stays then
    start_row = start_row + 1
  end
  local function moved(row)
    if row < start_row then
      return row
    elseif delta > 0 or row >= start_row - delta then
      return row + delta
    end
  end
  -- a range that lost its first line starts where the text after the gap
  -- now is, and one that lost its last line ends before the gap
  local function first_row(row)
    return moved(row) or changed
  end
  local function last_row(row)
    return moved(row) or start_row - 1
  end
  -- what each server last said
  for id, answer in pairs(st.answers) do
    local kept = {}
    for _, r in ipairs(answer) do
      r.startLine, r.endLine = first_row(r.startLine), last_row(r.endLine)
      if r.endLine >= r.startLine then
        kept[#kept + 1] = r
      end
    end
    st.answers[id] = kept
  end
  if not st.ranges then
    return
  end
  local owners = {}
  for row, who in pairs(st.owners) do
    local to = moved(row)
    if to then
      owners[to] = who
    end
  end
  -- (a range left with a single line is gone)
  local ranges = {}
  for _, r in ipairs(st.ranges) do
    r.s, r.e = first_row(r.s), last_row(r.e)
    if r.e > r.s then
      ranges[#ranges + 1] = r
    end
  end
  st.ranges, st.owners, st.moved = ranges, owners, true
end

local autofolded = {} ---@type table<integer, true?> buffers whose imports have been closed since they were loaded

--- Close the auto-folded kinds in every window showing the buffer: once
--- for each time the buffer is loaded, as soon as a window shows it. (Not
--- again when a server is restarted: by then they may have been opened.)
function autofold(buf)
  local st = states[buf]
  if autofolded[buf] or not (st and st.levels) then
    return
  end
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    -- (in a window that folds the plugin's way: another's folds are its
    -- own, and one that does not fold that way YET is no first showing:
    -- the regions of a syntax tree are there before the window is taken)
    local ours = api.nvim_win_get_config(win).relative == "" and expr.folds(win)
    if ours then
      autofolded[buf] = true -- (with the switch off too: switched on later, it is for files opened after)
    end
    if ours and config.options.close_imports then
      api.nvim_win_call(win, function()
        for _, r in ipairs(st.ranges) do
          if r.kind and autofold_kinds[r.kind] then
            local s, e = making.fold(buf, win, r.s, r.e)
            if s then
              folds.close_exact(s, e)
            end
          end
        end
      end)
    end
  end
end

M.gone, M.reread, M.text_of, M.update, M.shift = gone, reread, text_of, update, shift
M.autofolded, M.autofold = autofolded, autofold

return M
