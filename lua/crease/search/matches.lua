-- The lines a search's pattern matches: by Vim's own search from line to
-- line, which keeps to a time, and by `:global`, which finds what Vim
-- lights with the pattern's own case and magic.
local M = {}

local config = require("crease.config")
local guard = require("crease.guard")

--- The lines the command below is at, one after another.
local lines ---@type { [integer]: integer, over: string? }?

local listed ---@type fun()

--- Called by the command that lists a search's lines, on each of them.
--- (Through the guard: the command says nothing of an error raised at a
--- line.) The command calls it by the name of `crease.search`, which
--- hands it out.
function M.matched()
  guard.try("a search's lines listed", listed)
end

listed = function()
  if not lines then
    return
  end
  local lnum = vim.fn.line(".")
  lines[#lines + 1] = lnum
  if lines.over then
    -- (a match that goes on over lines: to its last line)
    local last = vim.fn.searchpos(lines.over, "cenW")[1]
    for l = lnum + 1, math.min(last, lnum + 200) do
      lines[#lines + 1] = l
    end
  end
end

--- The lines of a pattern by Vim's search() from line to line. For a
--- pattern being typed: a `:global` while a search is typed leaves its
--- matches unlit, and a pattern that is typed has nothing of its own
--- beside the options (a pattern of none is the last one, with what it
--- has). And before the command below, with `whole`: search() gives a
--- pattern up when its time is over, and the command has no time to keep
--- to.
---@param whole? boolean no bound on the time all the lines take together: only on each search
---@return integer[]? none where they are more than `search.limit`, or take too long
local function matches_typed(pat, whole)
  local limit, till = config.options.search.limit, whole and math.huge or vim.uv.hrtime() + 3e8
  local over = pat == "" and vim.fn.getreg("/") or pat
  over = (over:find("\\n") or over:find("\\_")) ~= nil
  local found, view = {}, vim.fn.winsaveview() ---@type integer[]?, table
  local lnum, last = 1, vim.api.nvim_buf_line_count(0)
  while found and lnum <= last do
    -- (by Vim's own function: the API's works the window's top line out
    -- at every call, and there is a call for each line with a match)
    vim.fn.cursor(lnum, 1)
    local asked = vim.uv.hrtime()
    local ok, at = pcall(vim.fn.search, pat, "cnW", 0, 100)
    if not ok or at == 0 then
      -- (none further on; or Vim gave the search up, its time being over
      -- or the pattern too much for it: the lines so far are not all of
      -- them then)
      if (ok and vim.uv.hrtime() - asked >= 9e7) or (not ok and #found > 0) then
        found = nil
      end
      break
    end
    found[#found + 1] = at
    if over then
      vim.fn.cursor(at, 1)
      for l = at + 1, math.min(vim.fn.searchpos(pat, "cenW", 0, 100)[1], at + 200) do
        found[#found + 1] = l
      end
    end
    lnum = at + 1
    if (limit > 0 and #found > limit) or vim.uv.hrtime() > till then
      found = nil
    end
  end
  vim.fn.winrestview(view)
  return found
end

--- The lines of the current window's buffer that hold a match of the
--- pattern highlighted, as Vim's own search finds them: `:global` with
--- no pattern is the last one used, with its case and its magic as Vim
--- has them (after `*` no 'smartcase', after `:s` the substitute's).
---@return integer[]
---@return integer[]? none where they are more than `search.limit`
local function matches(pat)
  local limit = config.options.search.limit
  -- (First by search(), which says in time that a pattern is on more
  -- lines than may be unfolded, or that Vim cannot get through it: a
  -- pattern that takes the engine for ever on one line would hold the
  -- editor in the command below, at every change of the text.)
  if not matches_typed(pat, true) then
    return nil
  end
  local found = { over = (pat:find("\\n") or pat:find("\\_")) and pat or nil }
  lines = found
  local view = vim.fn.winsaveview()
  -- (The command makes a call for every line it finds, and a letter is
  -- on most lines of a long file: so it is given the file a stretch of
  -- lines at a time, and no more of it once the lines are more than may
  -- be unfolded. With folding switched off meanwhile: a stretch that
  -- ends in a closed fold is taken to that fold's end, and one that
  -- begins in it from its beginning. Switched on again, every fold is as
  -- it was.)
  local last = vim.api.nvim_buf_line_count(0)
  local stretch = limit > 0 and limit + 1 or last
  local first = 1
  local folding = vim.wo.foldenable
  if folding then
    vim.cmd("noautocmd setlocal nofoldenable")
  end
  -- (whatever becomes of the command, an interrupt too: folding is on
  -- again after it, and the window where it was)
  local ok, err = pcall(function()
    while first <= last and (limit == 0 or #found <= limit) do
      vim.cmd(
        ("silent! keepjumps keeppatterns %d,%dglobal//lua require('crease.search').matched()"):format(
          first,
          math.min(first + stretch - 1, last)
        )
      )
      first = first + stretch
    end
  end)
  if folding then
    vim.cmd("noautocmd setlocal foldenable")
  end
  vim.fn.winrestview(view)
  lines = nil
  if not ok then
    error(err, 0)
  end
  return (limit == 0 or #found <= limit) and found or nil
end

M.matches, M.matches_typed = matches, matches_typed

return M
