-- Folds persist across sessions, like IntelliJ, but only when they'd still
-- cover the same code. Each closed fold is saved with a fingerprint of the
-- text it hides; on reopen it's closed again only if that exact text is
-- still there, at the same lines or wherever it moved to. Edited or gone,
-- the fold stays open rather than hiding the wrong lines.
--
-- Restoring has to outlast two rebuilds of the window's folds: treesitter's
-- first passes (levels arrive asynchronously and can reopen everything),
-- and the language server's ranges replacing treesitter's structure a bit
-- later (`rebuilt` is for that one).
--
-- State lives in the `persist.dir` option's directory, one JSON file per
-- path and named by it: each fold's lines, its first line as it reads (a
-- fold that has moved is looked for by it) and a hash of its text.
--
-- What is kept of a file is in crease.persist.file, and the closing of
-- its folds again in crease.persist.apply: here are the windows taken up
-- for a buffer, and when each is read and closed.
local M = {}

local applying = require("crease.persist.apply")
local config = require("crease.config")
local guard = require("crease.guard")
local stored = require("crease.persist.file")
local locate_all, apply, signature = applying.locate_all, applying.apply, applying.signature
local may_open = applying.may_open
local dir, state_file, entries, closed_folds = stored.dir, stored.state_file, stored.entries, stored.closed_folds

local function real_file(buf)
  local name = vim.api.nvim_buf_get_name(buf)
  return vim.bo[buf].buftype == "" and name ~= "" and vim.fn.filereadable(name) == 1
end

--- A window whose fold state is the user's: not one the options say to
--- skip (a floating window, unless they say otherwise; a picker's preview
--- loads the real file's buffer, and browsing past a file in a picker must
--- never count as "no folds closed"). One with folding switched off is the
--- user's too: Vim keeps which of its folds are closed, and they are read
--- and closed there all the same.
local function real_window(win)
  return vim.api.nvim_win_is_valid(win) and not config.options.persist.skip_window(win)
end

---@class crease.persist.Window a window taken up for a buffer: by BufWinEnter, or as a copy of another when it was made
---@field buf integer the buffer it was taken up for
---@field folds crease.persist.Fold[] the folds kept for the buffer then
---@field applied table<integer, boolean> which of them found a fold to close; the rest wait for the server's folds
---@field used integer when the window was last entered, as a count: of two windows on a file, the one entered last has the file's folds
---@field signature string? set while watching for treesitter rebuilding the folds (which reopens everything):
--- a rebuild changes the fold *levels*, which a user's zo never does, so that's the signal to re-apply on
---@field tick integer? changedtick at the restore; an edit ends the watching
local windows = {} ---@type table<integer, crease.persist.Window>

--- Where the folds were kept (`persist.dir`) as the windows were taken up.
local from ---@type string?

--- How many times a window has been entered or taken up as the current one.
local entered = 0

--- What was closed in each window of a buffer as it was unloaded to be read
--- again (`:edit!`): Vim opens every fold then, in every window.
local reloading = {} ---@type table<integer, { buf: integer, folds: crease.persist.Fold[] }>

--- The window whose folds are the file's: of those that show the buffer,
--- in any tab page, the one entered last (the current one, if it does).
---@return integer?
local function window_of(buf)
  local best
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local w = windows[win]
    if w and w.buf == buf and real_window(win) and (not best or w.used > windows[best].used) then
      best = win
    end
  end
  return best
end

--- Whether the window's folds were built anew since the folds kept were
--- closed in it (treesitter's first passes do that, and open everything).
--- Told only while the folds are watched, and never after an edit, whose
--- own fold changes are the user's.
---@param w crease.persist.Window
---@return boolean?
local function rebuilt_since(buf, win, w)
  return w.signature and w.tick == vim.api.nvim_buf_get_changedtick(buf) and signature(buf, win, w.folds) ~= w.signature
end

--- Close the folds kept again after such a rebuild, and note the fold
--- levels as they are now: once for each rebuild, what is opened after
--- this is the user's.
---@param w crease.persist.Window
local function put_back(buf, win, w)
  apply(buf, win, w.folds, w.applied)
  w.signature = signature(buf, win, w.folds)
end

--- What is to be kept of a window: what is closed in it, and before that
--- the folds kept that still wait for a fold to close. It does two things
--- on the way: the folds kept are put back first, if the window's folds
--- were built anew while they are watched, so that what is read is what
--- the user left; and a fold kept that is found closed waits no more:
--- from here on it is kept only while it is closed.
---@param w crease.persist.Window
---@return crease.persist.Fold[]
local function kept(buf, win, w)
  if rebuilt_since(buf, win, w) then
    put_back(buf, win, w)
  end
  -- What is closed inside a closed fold is found by opening that fold and
  -- closing it again: where one may be opened (`may_open`). Elsewhere the
  -- folds in plain sight alone are kept.
  local closed = closed_folds(win, may_open(win))
  -- A fold kept that has found no fold to close yet (its folds are the
  -- server's, and the server has not answered) stays kept, where its text
  -- is now: leaving early does not forget it. One that is closed after
  -- all, by hand, is a closed fold like any other from here on.
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local waiting = {}
  local where ---@type table<integer, integer>? where the folds kept lie now: worked out for the first that waits
  for i, fold in ipairs(w.folds) do
    local at ---@type integer?
    if not w.applied[i] then
      where = where or locate_all(w.folds, lines)
      at = where[i]
    end
    if at then
      local stop = at + fold.stop - fold.start
      for _, c in ipairs(closed) do
        w.applied[i] = w.applied[i] or (c.start == at and c.stop == stop)
      end
      if not w.applied[i] then
        waiting[#waiting + 1] = { start = at, stop = stop, head = fold.head, hash = fold.hash }
      end
    end
  end
  -- (the ones waiting first: at the next load one of them may lie inside
  -- a closed fold, which need not be opened for it if it comes first)
  return vim.list_extend(waiting, closed)
end

--- Keep what is closed in the window (the current one if none is given)
--- for its buffer's file, or forget the file if nothing is. Nothing is
--- done for a window that was not taken up for the buffer, one the options
--- say to skip, or one in diff mode (what is closed there is diff's doing,
--- the lines that are the same); nor for a buffer that is not loaded.
---@param buf integer 0 for the current one
---@param win? integer
function M.save(buf, win)
  buf = buf == 0 and vim.api.nvim_get_current_buf() or buf
  win = win or vim.api.nvim_get_current_win()
  local w = windows[win]
  if not (w and w.buf == buf) or not real_file(buf) or not real_window(win) or vim.wo[win].diff then
    return
  elseif not vim.api.nvim_buf_is_loaded(buf) then
    -- Neovim ended from outside (a signal, or the program it runs in gone)
    -- unloads its buffers before their windows are left: their folds are
    -- there still, their text is not. (`v:dying` tells of a signal alone.)
    return
  end
  local folds_kept = kept(buf, win, w)
  local file = state_file(buf)
  if #folds_kept == 0 then
    vim.fn.delete(file)
    return
  end
  vim.fn.mkdir(dir(), "p")
  vim.fn.writefile({ vim.json.encode(folds_kept) }, file)
end

--- Close in a window taken up the folds kept for it (`w.folds`), once it
--- has folds to close; and again, should its folds be built anew within
--- a moment of that.
--- Treesitter fold levels arrive asynchronously after the buffer opens
--- (indent folds are there at once), and its first passes can rebuild the
--- window's folds, reopening anything closed in between. So: wait until
--- the fold structure where the saved folds go exists, apply, then watch a
--- little longer and re-apply only if the structure changes again. A fold
--- the user opens meanwhile leaves the structure alone and so is left alone.
--- (The window may be saved from all the while: a fold kept that has not
--- been closed yet stays kept.)
---@param w crease.persist.Window the window's record
---@param copied boolean the window is a copy of another: only what has yet to be closed is closed
local function close_when_ready(buf, win, w, copied)
  local deadline = vim.uv.now() + 10000
  local checks = { 500, 1000, 2000 } -- after applying: watch at these offsets
  local function alive()
    return windows[win] == w and vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf
  end
  --- Later, and with an error kept for :checkhealth and not thrown at
  --- whatever Neovim is doing by then.
  local function later(ms, fn)
    vim.defer_fn(function()
      guard.try("closing the folds kept", fn)
    end, ms)
  end
  local function watch(i)
    later(i == 1 and checks[1] or checks[i] - checks[i - 1], function()
      if not alive() or not w.signature then
        return
      end
      -- (what `rebuilt_since` asks, in two steps: an edit ends the watch)
      if w.tick ~= vim.api.nvim_buf_get_changedtick(buf) then
        w.signature = nil -- edited since the restore: the user's folds rule
        return
      end
      if signature(buf, win, w.folds) ~= w.signature then
        put_back(buf, win, w) -- rebuilt: keep watching
        return watch(1)
      end
      if checks[i + 1] then
        return watch(i + 1)
      end
      w.signature = nil
    end)
  end
  local function settle()
    if not alive() then
      return
    end
    local levels = signature(buf, win, w.folds)
    if levels:find("[1-9]") then
      -- (a copy of another window: only what has yet to be closed. The
      -- rest came across as it was there, closed or opened since.)
      apply(buf, win, w.folds, w.applied, copied)
      w.signature = signature(buf, win, w.folds)
      w.tick = vim.api.nvim_buf_get_changedtick(buf)
      return watch(1)
    end
    -- (no fold kept is to be found in the text: nothing to wait for)
    if levels:find("%d") and vim.uv.now() < deadline then
      later(250, settle)
    end
  end
  settle()
end

--- Take the window (the current one if none is given) up for its buffer,
--- and close in it the folds kept for the buffer's file, as soon as the
--- window has folds to close. With `from`, the folds are not read from
--- the file: the window is a copy of another (`from.applied`: what was
--- closed there already, and came across closed or was opened since), or
--- its buffer has been read again and these were closed in it before.
---@param buf integer 0 for the current one
---@param win? integer
---@param from? { folds: crease.persist.Fold[], applied?: table<integer, boolean> }
function M.load(buf, win, from)
  buf = buf == 0 and vim.api.nvim_get_current_buf() or buf
  win = win or vim.api.nvim_get_current_win()
  local w = { buf = buf, folds = {}, applied = {}, used = 0 }
  if win == vim.api.nvim_get_current_win() then
    entered = entered + 1
    w.used = entered
  end
  windows[win] = w
  if not real_file(buf) or not real_window(win) then
    return
  end
  if from then
    w.folds, w.applied = from.folds, vim.deepcopy(from.applied or {})
  else
    local file = state_file(buf)
    if vim.fn.filereadable(file) == 1 then
      local ok, saved = pcall(vim.json.decode, table.concat(vim.fn.readfile(file), "\n"))
      w.folds = ok and entries(saved) or {}
    end
  end
  local pending = false
  for i in ipairs(w.folds) do
    pending = pending or not w.applied[i]
  end
  if not pending then
    return -- nothing to close: the window's state is the user's from the start
  end
  close_when_ready(buf, win, w, from ~= nil and from.applied ~= nil)
end

--- The buffer's folds are about to be rebuilt from a new source (its
--- server's first answer), and what is closed carried across. While the
--- folds are watched this is the moment to look: if treesitter has rebuilt
--- them since the last look, what was closed is open, and would be
--- carried across open. (Unlike `put_back`, the fold levels are not noted
--- here: `rebuilt` notes the new source's, once its folds are there.)
local function rebuilding(buf)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local w = windows[win]
    if w and w.buf == buf and real_window(win) and rebuilt_since(buf, win, w) then
      apply(buf, win, w.folds, w.applied)
    end
  end
end

--- The buffer's folds were rebuilt from a new source: apply the saved
--- folds that found nothing to close before (a parameter list, a struct
--- literal: regions only the language server folds). The fold levels are
--- the new source's now: that is no rebuild of treesitter's for the watch
--- to answer, and what was opened by hand before it stays open.
local function rebuilt(buf)
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    local w = windows[win]
    if w and w.buf == buf and real_window(win) then
      apply(buf, win, w.folds, w.applied, true)
      if w.signature then
        w.signature = signature(buf, win, w.folds)
      end
    end
  end
end

--- The names of the two things done here, for the guard to say which of
--- them failed.
local keeping, closing = "keeping the closed folds", "closing the folds kept"

--- Keep a buffer's folds for its file (M.save), from the window whose
--- folds are the file's (`window_of`), if there is one.
local function save_buffer(buf)
  local win = window_of(buf)
  if win then
    M.save(buf, win)
  end
end

--- A buffer is leaving its window, was written, or is being unloaded:
--- its folds are kept for its file (`save_buffer`). A file's folds are
--- those of the window its buffer is leaving, or was written from
--- (`window_of`). BufUnload: `:edit!` reads the file again with no
--- BufWinLeave before, and Vim opens every fold in every window that
--- shows it: what each has closed is kept here for that window.
local function save_and_note(ev)
  save_buffer(ev.buf)
  if ev.event == "BufUnload" then
    for _, win in ipairs(vim.fn.win_findbuf(ev.buf)) do
      local w = windows[win]
      if w and w.buf == ev.buf and real_file(ev.buf) and real_window(win) and not vim.wo[win].diff then
        reloading[win] = { buf = ev.buf, folds = kept(ev.buf, win, w) }
      end
    end
  end
end

--- Neovim is being left: every file that is shown is kept, in any tab
--- page, before any other exit autocommand has run. BufWinLeave comes for
--- each buffer then as well, but not if someone's exit autocommand has
--- failed by then.
local function save_all()
  local seen = {}
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local buf = vim.api.nvim_win_get_buf(win)
    if not seen[buf] then
      seen[buf] = true
      guard.try(keeping, save_buffer, buf)
    end
  end
end

--- A buffer has come into a window. Where the buffer was read again,
--- every window that shows it is taken up for it (M.load) with what was
--- closed in it before. And the window it has come into, unless it was
--- one of those: as a copy of another window's record, where one shows
--- the file already, or with the folds kept of the file.
local function take_up(ev)
  -- (read again: every window that shows it has its own folds back)
  local shown = false
  for _, win in ipairs(vim.fn.win_findbuf(ev.buf)) do
    local was = reloading[win]
    reloading[win] = nil
    if was and was.buf == ev.buf then
      shown = shown or win == vim.api.nvim_get_current_win()
      M.load(ev.buf, win, { folds = was.folds })
    end
  end
  if not shown then
    -- (Shown in another window already, what is kept of the file is
    -- from before the folds opened and closed there since: nothing
    -- is closed from it. The window the file comes into is taken up
    -- as a copy of that one's record, as a split of it is, and has
    -- the folds Vim gives it: that window's, or its own from when
    -- it last showed the file.)
    local win, like = vim.api.nvim_get_current_win(), nil
    for _, other in ipairs(vim.fn.win_findbuf(ev.buf)) do
      local w = windows[other]
      if other ~= win and w and w.buf == ev.buf and real_window(other) and (not like or w.used > like.used) then
        like = w
      end
    end
    M.load(ev.buf, win, like and { folds = like.folds, applied = like.applied } or nil)
  end
end

--- A window made on a buffer that is shown already (`:split`, a tab page
--- of it, a window of some plugin's) brings no BufWinEnter. It starts as
--- a copy of a window that shows the buffer, closed folds and all: it is
--- taken up as a copy of that window's record. (If another buffer is to
--- be shown in it, BufWinEnter follows and takes it up for that.)
local function take_up_copy()
  local win = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_win_get_buf(win)
  local like
  for _, other in ipairs(vim.fn.win_findbuf(buf)) do
    local w = windows[other]
    if other ~= win and w and w.buf == buf and (not like or w.used > like.used) then
      like = w
    end
  end
  if like then
    M.load(buf, win, { folds = like.folds, applied = like.applied })
  end
end

--- A window is entered: of the windows taken up, it is the one entered
--- last from here (`used`).
local function note_entered()
  local w = windows[vim.api.nvim_get_current_win()]
  if w then
    entered = entered + 1
    w.used = entered
  end
end

--- A session saved with `folds` in 'sessionoptions' has closed folds by
--- their line numbers, in the folds each file has at this moment (another
--- fold, if the text has moved or its server has yet to answer), and has
--- set 'foldlevel', which opened what was closed here a moment before.
--- What is closed now is opened, and the folds kept are closed anew.
local function load_after_session()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    guard.try(closing, function()
      local buf = vim.api.nvim_win_get_buf(win)
      if real_file(buf) and real_window(win) and not vim.wo[win].diff then
        vim.api.nvim_win_call(win, function()
          vim.cmd("silent! %foldopen!")
        end)
        M.load(buf, win)
      end
    end)
  end
end

--- A window has closed: what is known of it here is forgotten. (A moment
--- later: WinClosed comes before the BufWinLeave of the same closing,
--- which is to find the window as it was taken up.)
local function forget_window(ev)
  local win = tonumber(ev.match)
  vim.schedule(guard.wrap("a closed window forgotten by the folds kept", function()
    if not vim.api.nvim_win_is_valid(win) then
      windows[win], reloading[win] = nil, nil
    end
  end))
end

function M.setup()
  local group = vim.api.nvim_create_augroup("crease_persist", { clear = true })
  if not config.options.persist.enabled then
    -- (switched off after it was on: nothing still waiting is closed, and
    -- nothing known of a window now is used when it is switched on again)
    for win in pairs(windows) do
      windows[win] = nil
    end
    from = nil
    return
  end
  -- (an error in an autocommand as Neovim is left can stop every exit
  -- autocommand after it, anyone's)
  vim.api.nvim_create_autocmd({ "BufWinLeave", "BufWritePost", "BufUnload" }, {
    group = group,
    callback = guard.wrap(keeping, save_and_note),
  })
  vim.api.nvim_create_autocmd("ExitPre", {
    group = group,
    callback = guard.wrap("the folds of every file kept as Neovim is left", save_all),
  })
  vim.api.nvim_create_autocmd("BufWinEnter", { group = group, callback = guard.wrap(closing, take_up) })
  vim.api.nvim_create_autocmd("WinNew", { group = group, callback = guard.wrap(closing, take_up_copy) })
  vim.api.nvim_create_autocmd("WinEnter", {
    group = group,
    callback = guard.wrap("noting the window entered last", note_entered),
  })
  vim.api.nvim_create_autocmd("SessionLoadPost", {
    group = group,
    callback = guard.wrap("the folds kept closed anew after a session", load_after_session),
  })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = guard.wrap("a closed window put off to be forgotten by the folds kept", forget_window),
  })
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = { "CreaseRebuilding", "CreaseRebuilt" },
    callback = guard.wrap(closing, function(ev)
      (ev.match == "CreaseRebuilding" and rebuilding or rebuilt)(ev.data.buf)
    end),
  })
  -- set up after files were shown (a plugin loaded late): their windows
  -- are taken up now. One taken up before keeps what it has, unless the
  -- folds are kept in another place now than it was taken up from (a
  -- setup() that names one, after the plugin has started with another):
  -- it is taken up anew, from there, and what is kept there is closed.
  local dir = config.options.persist.dir
  local moved = from ~= nil and from ~= dir
  from = dir
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if moved then
      windows[win] = nil
    end
    if not windows[win] then
      guard.try(closing, M.load, vim.api.nvim_win_get_buf(win), win)
    end
  end
end

return M
