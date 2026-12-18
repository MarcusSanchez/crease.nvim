-- One fold expression for every buffer, JetBrains-shaped.
--
-- Folds come from the language server's folding ranges once it has
-- answered (rust-analyzer, gopls, vtsls and the like know every bracket
-- region: a struct literal inside a closure, a wrapped argument list, an
-- if/else chain), from treesitter's fold queries until then or where no server
-- folds (or a server answers with none), and from indentation in files
-- with no parser. Treesitter also supplements servers that are thin: JSX
-- elements, Gleam's blocks, C's `#include` runs and `#ifdef` regions. A
-- language whose own regions fold a file by themselves (Python) is folded
-- by those alone, a server or none.
--
-- Server ranges are normalised first (crease.ranges.normalise): a fold takes its
-- closing bracket, a wrapped head and its body get folds of their own, and
-- neighbours that share a line get one fold for the chain of them. Which of
-- two neighbours has a shared line is decided when a fold is made
-- (crease.fold.make):
-- fold the if branch and it reads `if x { ... } else {`; fold the else branch
-- instead and it reads `} else { ... }` with the if body open.
--
-- Beyond that nothing closes a fold by itself: imports close when a file
-- opens (JetBrains does the same), and a fold Vim creates closed after an
-- edit (it does, whenever another fold is closed) is opened again.
local M = {}

local api = vim.api

local commands = require("crease.fold.commands")
local config = require("crease.config")
local events = require("crease.ranges.events")
local expr = require("crease.ranges.expr")
local folds = require("crease.window.folds")
local guard = require("crease.guard")
local making = require("crease.fold.make")
local normalise = require("crease.ranges.normalise")
local rebuild = require("crease.ranges.rebuild")
local settling = require("crease.fold.settle")
local state = require("crease.ranges.state")
local windows = require("crease.ranges.windows")
local states, state_of = state.states, state.of
local treesitter, reach = expr.treesitter, windows.reach
local gone, update, reread, autofolded = rebuild.gone, rebuild.update, rebuild.reread, rebuild.autofolded
local attach, attach_those_there, grown = events.attach, events.attach_those_there, events.grown
local told, left, shown, loading = events.told, events.left, events.shown, events.loading

-- What the other parts of this are known by from outside.
M.closing_keyword, M.opens_block = normalise.closing_keyword, normalise.opens_block
M.normalise, M.resolve, M.levels = normalise.normalise, normalise.resolve, normalise.levels
M.foldexpr, M.fold, M.toggle, M.is_leftover = expr.foldexpr, making.fold, commands.toggle, settling.is_leftover
M.close, M.toggle_all, M.close_all = commands.close, commands.toggle_all, commands.close_all

--- The buffer's normalised ranges (a server's, or the syntax tree's where
--- its regions fold a file by themselves), 1-based `{ start, stop }` pairs
--- (for tests and :lua inspection); nil where the buffer has none.
function M.ranges(buf)
  local st = state_of(buf)
  if not (st and st.levels) then -- (ranges kept while someone types fold nothing yet)
    return nil
  end
  -- (the server's: not the folds made of a run of them)
  return vim.tbl_map(
    function(r)
      return { r.s + 1, r.e + 1 }
    end,
    vim.tbl_filter(function(r)
      return not r.joined
    end, st.ranges)
  )
end

--- The fold kind ("imports", "comment", "region") a server or the syntax
--- tree gave the fold spanning exactly these 1-based lines, if it has one.
function M.kind(buf, start, stop)
  local st = state_of(buf)
  if not (st and st.levels) then
    return nil
  end
  for _, r in ipairs(st.ranges) do
    if r.s == start - 1 and r.e == stop - 1 then
      return r.kind
    end
  end
end

--- Whether the buffer's folds are by region: its language server's, or
--- its syntax tree's where those fold a file by themselves.
function M.has(buf)
  local st = state_of(buf)
  return st ~= nil and st.levels ~= nil
end

--- What the buffer's folds say about the lines `lnum..last` of a fold: a
--- fold inside another tells where a stretch of it ends, which is what its
--- fold line needs to know and would else ask a syntax tree. A function's
--- parameters end on the line its body starts on; an if's first branch
--- ends on the line the next one begins.
---@param buf integer
---@param lnum integer a line of the fold, 1-based: its first, or one its fold line has gone on with
---@param last integer the fold's last line
---@return integer? goes_on the last line of the smallest fold that starts on `lnum` and ends before `last`
---@return integer? opens the first line of the smallest fold that ends on `last` and starts after `lnum`
function M.inside(buf, lnum, last)
  local st = state_of(buf)
  if not (st and st.levels) then
    return
  end
  local goes_on, opens
  for _, r in ipairs(st.ranges) do
    if r.s == lnum - 1 and r.e < last - 1 and (not goes_on or r.e + 1 < goes_on) then
      goes_on = r.e + 1
    end
    if r.e == last - 1 and r.s > lnum - 1 and (not opens or r.s + 1 > opens) then
      opens = r.s + 1
    end
  end
  return goes_on, opens
end

--- Vim does not work an expression's folds out again when Insert mode is
--- left, as it does those of its own indent method: a line typed in
--- keeps the level it had while it was blank, or has none. Where the
--- levels are by indentation, they are worked out for the lines that
--- were typed in, and what they make is left open as Vim's own method
--- leaves it. (A server's levels follow its next answer; treesitter's
--- are Neovim's own to bring up to date: see `text_changed`.)
local function insert_ended(ev)
  local first, last = vim.fn.line("'["), vim.fn.line("']")
  if expr.source(ev.buf) ~= "indent" or first < 1 or last < first then
    return
  end
  for _, win in ipairs(vim.fn.win_findbuf(ev.buf)) do
    if expr.folds(win) then
      windows.worked_out(win, ev.buf, first - 1, last)
    end
  end
end

--- Neovim brings treesitter's fold levels up to date when the buffer's
--- tree is read again, and has it read itself only where lines came or
--- went. After a change inside a line they follow whoever reads the tree
--- next: treesitter's highlighting, at the next draw. Where there is none
--- the tree is read here as the text changes (what was typed in Insert
--- mode, when that is left), or a region the change unmade and its
--- undoing made again would stay unfolded.
local function text_changed(ev)
  if expr.source(ev.buf) ~= "treesitter" or vim.treesitter.highlighter.active[ev.buf] then
    return
  end
  for _, win in ipairs(vim.fn.win_findbuf(ev.buf)) do
    if expr.folds(win) then
      local ok, parser = pcall(vim.treesitter.get_parser, ev.buf, nil, { error = false })
      if ok and parser then
        pcall(parser.parse, parser)
      end
      return
    end
  end
end

--- A server has come to a buffer: one that folds is asked for the
--- buffer's folds, and has them kept from here on (`attach`).
local function came(ev)
  local client = vim.lsp.get_client_by_id(ev.data.client_id)
  if client then
    attach(ev.buf, client)
  end
end

function M.setup()
  -- another filetype, another parser; and a buffer's number may be used
  -- again once it is wiped
  local expression = api.nvim_create_augroup("crease_expression", { clear = true })
  api.nvim_create_autocmd({ "FileType", "BufWipeout" }, {
    group = expression,
    callback = guard.wrap("a buffer's way of folding seen anew at its filetype or its end", function(ev)
      treesitter[ev.buf] = nil
      if ev.event == "FileType" then
        grown(ev.buf)
      end
    end),
  })
  -- (a fold made of a run of branches, opened since: gone;
  -- and what a fold command of Vim's own left of a range, put right)
  folds.fold_read = settling.read
  api.nvim_create_autocmd("SafeState", {
    group = expression,
    callback = guard.wrap("the folds put right when Vim is idle", settling.settle),
  })
  -- (the lines typed in have their levels by indentation worked out; a
  -- syntax tree that nobody else reads is read again as the text changes)
  api.nvim_create_autocmd("InsertLeave", {
    group = expression,
    callback = guard.wrap("the folds worked out after Insert mode", insert_ended),
  })
  api.nvim_create_autocmd("TextChanged", {
    group = expression,
    callback = guard.wrap("a changed text's folds read again", text_changed),
  })
  -- a window told to fold another way asks the expression no more, until
  -- it does
  api.nvim_create_autocmd("OptionSet", {
    group = expression,
    pattern = { "foldmethod", "foldexpr" },
    callback = guard.wrap("a window's asking forgotten as its folding is set", function()
      expr.asked[api.nvim_get_current_win()] = nil
    end),
  })
  api.nvim_create_autocmd("WinClosed", {
    group = expression,
    callback = guard.wrap("a closed window's asking forgotten", function(ev)
      expr.asked[tonumber(ev.match)] = nil
    end),
  })
  -- a buffer loaded again is a file opened again
  api.nvim_create_autocmd({ "BufUnload", "BufWipeout" }, {
    group = expression,
    callback = guard.wrap("what was kept of a buffer's folds forgotten as it is unloaded", function(ev)
      autofolded[ev.buf], gone[ev.buf], reread[ev.buf], loading[ev.buf] = nil, nil, nil, nil
    end),
  })
  folds.reach = reach
  local group = api.nvim_create_augroup("crease_ranges", { clear = true })
  if not config.options.sources.lsp then
    -- no server folds: what was learned from one is dropped, and nothing
    -- below listens for more
    for buf in pairs(states) do
      states[buf] = nil
      update(buf)
    end
  end
  api.nvim_create_autocmd("BufWinEnter", {
    group = group,
    callback = guard.wrap("a buffer's folds as a window shows it", shown),
  })
  api.nvim_create_autocmd({ "BufReadPre", "BufNewFile" }, {
    group = group,
    callback = guard.wrap("a file noted as it begins to be read", function(ev)
      loading[ev.buf] = true
    end),
  })
  -- the buffers there are, in a language whose own regions fold a file
  -- (or in one no more: `sources.treesitter` switched off)
  for _, buf in ipairs(api.nvim_list_bufs()) do
    grown(buf)
  end
  if not config.options.sources.lsp then
    return
  end
  api.nvim_create_autocmd("LspAttach", {
    group = group,
    callback = guard.wrap("a buffer's folds as a server comes to it", came),
  })
  attach_those_there()
  api.nvim_create_autocmd("LspNotify", { group = group, callback = guard.wrap("a server asked after a change", told) })
  api.nvim_create_autocmd("LspDetach", {
    group = group,
    callback = guard.wrap("a buffer's folds as a server leaves it", left),
  })
end

return M
