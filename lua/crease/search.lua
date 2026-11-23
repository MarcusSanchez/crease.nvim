-- A search doesn't unfold what it passes through.
--
-- Vim's 'foldopen' includes "search", so every match a search lands on
-- opens its fold for good; a few `n` presses leave the file unfolded.
-- Here a search motion that lands inside a closed fold opens that fold
-- only while the cursor is in it: step out and it closes again, unless
-- the text inside was edited meanwhile. Folds the search merely passed
-- over never open at all.
local M = {}

local config = require("crease.config")

---@class crease.search.Visit the folds a search motion opened in a window
---@field buf integer
---@field folds { start: integer, stop: integer }[] outermost first, as opened
---@field tick integer changedtick when they were opened

local visits = {} ---@type table<integer, crease.search.Visit>

--- The window a search was just typed in (`/`, `?`), until the fold it
--- lands in has been opened: that is done when the search has jumped,
--- which is after its command line is left.
local awaited ---@type integer?

--- After a search motion: the closed folds the cursor landed in, if any,
--- open for the visit, one level at a time, so each is known and can be
--- put back exactly (opening all at once would leave inner folds open
--- behind a re-closed outer one).
local function reveal()
  local win = vim.api.nvim_get_current_win()
  local lnum = vim.api.nvim_win_get_cursor(win)[1]
  if vim.fn.foldclosed(lnum) == -1 then
    return
  end
  local v = { buf = vim.api.nvim_get_current_buf(), folds = {}, tick = vim.api.nvim_buf_get_changedtick(0) }
  for _ = 1, 20 do -- one nesting level per zo
    local start = vim.fn.foldclosed(lnum)
    if start == -1 then
      break
    end
    v.folds[#v.folds + 1] = { start = start, stop = vim.fn.foldclosedend(lnum) }
    vim.cmd("silent! normal! zo")
  end
  visits[win] = v
end

--- On every cursor move: a visited fold the cursor has left closes again,
--- innermost first, unless the text was edited meanwhile.
local function leave()
  local win = vim.api.nvim_get_current_win()
  local v = visits[win]
  if not v then
    return
  end
  local lnum = vim.api.nvim_win_get_cursor(win)[1]
  local outer = v.folds[1]
  if vim.api.nvim_get_current_buf() == v.buf and lnum >= outer.start and lnum <= outer.stop then
    return
  end
  visits[win] = nil
  if vim.api.nvim_get_current_buf() == v.buf and vim.api.nvim_buf_get_changedtick(0) == v.tick then
    local close = require("crease.folds").close_exact
    for i = #v.folds, 1, -1 do
      close(v.folds[i].start, v.folds[i].stop)
    end
  end
end

--- The folds a search opened for the current visit in the window, if the
--- text is unchanged since: they count as closed (they are kept that
--- way).
---@return { start: integer, stop: integer }[]
function M.visiting(win)
  local v = visits[win]
  if not v or vim.api.nvim_win_get_buf(win) ~= v.buf or vim.api.nvim_buf_get_changedtick(v.buf) ~= v.tick then
    return {}
  end
  return v.folds
end

--- Run a search motion (`n`, `N`, `*`, `#` ...) with the count typed, and
--- reveal where it lands. The key is Vim's own: `n` and `N` go the way of
--- the last search, and a pattern that is not found is Vim's error, said
--- as Vim words it (raised from a mapping it would come with a
--- traceback). With the visit switched off it is the key and no more.
---@param key string as typed, or by its name
function M.motion(key)
  local typed = vim.api.nvim_replace_termcodes(key, true, false, true)
  local ok, err = pcall(vim.cmd, ("normal! %d%s"):format(vim.v.count1, typed))
  if not ok then
    vim.notify((tostring(err):gsub("^.*Vim%(normal%):", "")), vim.log.levels.ERROR)
    return
  end
  if config.options.search.visit then
    leave() -- the fold the previous match was in, if this one left it
    reveal()
  end
end

--- Whether `search` was taken out of 'foldopen' here, to be given back.
local took_search = false

function M.setup()
  local folds = require("crease.folds")
  local group = vim.api.nvim_create_augroup("crease_search", { clear = true })
  if not config.options.search.visit then
    -- switched off: a search opens folds as 'foldopen' says again, and no
    -- fold counts as visited
    folds.visiting, folds.opening = nil, nil
    for win in pairs(visits) do
      visits[win] = nil
    end
    if took_search then
      vim.opt.foldopen:append("search")
      took_search = false
    end
    return
  end
  folds.visiting = M.visiting
  folds.opening = function(win)
    return awaited == win
  end
  if vim.list_contains(vim.opt.foldopen:get(), "search") then
    vim.opt.foldopen:remove("search")
    took_search = true
  end
  vim.api.nvim_create_autocmd("CmdlineLeave", {
    group = group,
    pattern = { "/", "\\?" },
    callback = function()
      if vim.v.event.abort then
        return
      end
      local before = vim.api.nvim_win_get_cursor(0)
      awaited = vim.api.nvim_get_current_win()
      vim.schedule(function() -- the jump happens after this event
        awaited = nil
        local after = vim.api.nvim_win_get_cursor(0)
        if after[1] ~= before[1] or after[2] ~= before[2] then
          reveal() -- a search that found nothing moved nothing: no visit
        end
      end)
    end,
  })
  vim.api.nvim_create_autocmd("CursorMoved", { group = group, callback = leave })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function(ev)
      visits[tonumber(ev.match)] = nil
    end,
  })
  -- The folds were built anew (a server's first answer): what counts as
  -- closed was closed again, a visited fold with it, though the cursor is
  -- in it. It is opened again for the visit. (A fold inside a closed one
  -- cannot be closed, so of the visited folds only the outermost was: the
  -- ones inside it are still open, and stay in the visit.)
  vim.api.nvim_create_autocmd("User", {
    group = group,
    pattern = "CreaseFolded",
    callback = function(ev)
      for win, v in pairs(visits) do
        if
          v.buf == ev.data.buf
          and vim.api.nvim_win_is_valid(win)
          and vim.api.nvim_win_get_buf(win) == v.buf
          and vim.api.nvim_buf_get_changedtick(v.buf) == v.tick
        then
          vim.api.nvim_win_call(win, reveal)
          local now = visits[win]
          if now ~= v then
            for _, f in ipairs(v.folds) do
              local known = false
              for _, g in ipairs(now.folds) do
                known = known or (g.start == f.start and g.stop == f.stop)
              end
              if not known then
                now.folds[#now.folds + 1] = f
              end
            end
            table.sort(now.folds, function(a, b)
              return a.stop - a.start > b.stop - b.start -- outermost first
            end)
          end
        end
      end
    end,
  })
end

return M
