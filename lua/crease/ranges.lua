-- One fold expression for every buffer, JetBrains-shaped.
--
-- Folds come from the language server's folding ranges once it has
-- answered (rust-analyzer, gopls, vtsls and the like know every bracket
-- region: a struct literal inside a closure, a wrapped argument list, an
-- if/else chain), from treesitter's fold queries until then or where no server
-- folds (or a server answers with none), and from indentation in files
-- with no parser. Treesitter also supplements servers that are thin: JSX
-- elements, Gleam's blocks, C's `#include` runs and `#ifdef` regions.
--
-- Server ranges are normalised first (crease.normalise): a fold takes its
-- closing bracket, a wrapped head and its body get folds of their own, and
-- neighbours that share a line get one fold for the chain of them. Which of
-- two neighbours has a shared line is decided when a fold is made (M.fold):
-- fold the if branch and it reads `if x { ... } else {`; fold the else branch
-- instead and it reads `} else { ... }` with the if body open.
--
-- Beyond that nothing closes a fold by itself: imports close when a file
-- opens (JetBrains does the same), and a fold Vim creates closed after an
-- edit (it does, whenever another fold is closed) is opened again.
local config = require("crease.config")
local folds = require("crease.folds")

local M = {}

--- How long after the last change the regions of a syntax tree are read
--- again, in milliseconds, where they fold a file with no server.
M.pause = 120

local api = vim.api

local expr = require("crease.expr")
local normalise = require("crease.normalise")
local rebuild = require("crease.rebuild")
local server = require("crease.server")
local state = require("crease.state")
local toggle = require("crease.toggle")
local windows = require("crease.windows")
local states, state_of = state.states, state.of
local treesitter, reach = expr.treesitter, windows.reach
local gone, text_of, update, shift = rebuild.gone, rebuild.text_of, rebuild.update, rebuild.shift
local reread = rebuild.reread
local autofolded, autofold = rebuild.autofolded, rebuild.autofold
local apply, ask, supports, alone = server.apply, server.ask, server.supports, server.alone

-- What the other parts of this are known by from outside.
M.closing_keyword, M.opens_block = normalise.closing_keyword, normalise.opens_block
M.normalize, M.resolve, M.levels = normalise.normalize, normalise.resolve, normalise.levels
M.foldexpr, M.fold, M.toggle, M.left = expr.foldexpr, toggle.fold, toggle.toggle, toggle.left
M.close, M.toggle_all, M.close_all = toggle.close, toggle.toggle_all, toggle.close_all

--- The buffer's normalised server ranges, 1-based `{ start, stop }` pairs
--- (for tests and :lua inspection); nil without server folds.
function M.ranges(buf)
  local st = state_of(buf)
  if not (st and st.levels) then -- (ranges kept while someone types fold nothing yet)
    return nil
  end
  -- (the server's: not the folds the toggle makes of a run of them)
  return vim.tbl_map(
    function(r)
      return { r.s + 1, r.e + 1 }
    end,
    vim.tbl_filter(function(r)
      return not r.joined
    end, st.ranges)
  )
end

--- The server's fold kind ("imports", "comment", "region") for the fold
--- spanning exactly these 1-based lines, if it has one.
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

--- Whether the buffer's folds come from its language server.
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

--- Whether every fold the server gave stands where it stood, in a text
--- that has been read again: its first line and its last as they were,
--- each on its row. (A line changed inside a fold moves no fold, and
--- neither do lines added below the last one.)
local function stands(buf, st)
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  for _, r in ipairs(st.ranges) do
    if not r.head or lines[r.s + 1] ~= r.head or lines[r.e + 1] ~= r.tail then
      return false
    end
  end
  return #st.ranges > 0
end

--- Where the regions of a buffer's syntax tree fold it by themselves
--- (`st.tree`), no answer is waited for after a change: the regions are
--- read again a moment after the last one, as an answer would come.
local function again(buf, st)
  if st.waiting then
    return -- (one wait at a time, however many changes come during it)
  end
  st.waiting = true
  local function wait(edits)
    vim.defer_fn(function()
      if states[buf] ~= st then
        return
      elseif st.edits ~= edits then
        return wait(st.edits) -- changed again meanwhile: a moment after that change, then
      end
      st.waiting = nil
      if api.nvim_buf_is_loaded(buf) then
        apply(buf, st)
      end
    end, M.pause)
  end
  wait(st.edits)
end

--- A buffer's folds are kept from here on: its state, made once, which
--- moves with its lines.
---@return crease.State
local function kept(buf)
  if not states[buf] then
    local st = { owners = {}, answers = {}, edits = 0 }
    states[buf] = st
    api.nvim_buf_attach(buf, false, {
      on_bytes = function(_, _, _, start_row, start_col, _, old_row, _, _, new_row)
        if states[buf] ~= st then
          return true
        end
        st.edits = st.edits + 1
        -- the line the change starts in stays where it is if there is
        -- text before the change (not if that is only its indentation)
        local stays = start_col > 0
          and api.nvim_buf_get_text(buf, start_row, 0, start_row, start_col, {})[1]:find("%S") ~= nil
        shift(st, start_row, stays, old_row, new_row)
        if st.tree then
          again(buf, st)
        end
      end,
      on_reload = function() -- another text altogether
        if states[buf] == st and st.levels and stands(buf, st) then
          -- ... or the text there was, as far as its folds go: they are
          -- left as they are, closed ones closed, until the server has
          -- answered for the text there is
          st.edits = st.edits + 1
        elseif states[buf] == st then
          -- Vim still has the folds of the text there was, and which of
          -- them are closed. That is kept, to find them again in the
          -- server's folds of the text there is; and they are opened,
          -- since Vim would carry them across by their place, where
          -- other lines may be now. (Not in a window in diff mode: its
          -- folds are diff's. And with no folds of the server's in
          -- force, read again before it has answered for the last text,
          -- what was kept then stands.)
          if st.levels then
            local closed = folds.snapshot(buf)
            for win, list in pairs(closed) do
              if vim.wo[win].diff then
                closed[win] = nil
              else
                api.nvim_win_call(win, function()
                  for _, fold in ipairs(list) do
                    vim.cmd(("silent! %d,%dfoldopen!"):format(fold.start, fold.stop))
                  end
                end)
              end
            end
            reread[buf] = { ranges = st.ranges, closed = closed }
          end
          st.ranges, st.levels, st.moved, st.owners, st.answers = nil, nil, nil, {}, {}
          st.edits = st.edits + 1
        end
        if states[buf] == st and st.tree then
          again(buf, st)
        end
      end,
      on_detach = function()
        if states[buf] == st then
          states[buf] = nil
        end
      end,
    })
  end
  return states[buf]
end

--- A server that folds has the buffer: keep its ranges for it from here
--- on, and ask for them.
local function attach(buf, client)
  if not supports(client, buf) or vim.bo[buf].buftype ~= "" then
    return
  end
  kept(buf)
  ask(buf, client)
end

--- The buffers that are being read and that no window has shown yet.
local loading = {} ---@type table<integer, true?>

--- A buffer in a language whose regions fold a file by themselves, read
--- from its syntax tree: they fold it from here on, a server or none.
--- And a buffer that is in such a language no more, with no server to
--- fold it, has Neovim's own folds back.
local function grown(buf)
  if not api.nvim_buf_is_loaded(buf) or vim.bo[buf].buftype ~= "" then
    return
  end
  local st = states[buf]
  if alone(buf) then
    st = kept(buf)
    if not st.tree then
      -- (a file's regions are read as its filetype is set, which is
      -- before a window has shown it: what a first answer brings about,
      -- kept folds closed again and imports closed, waits for that)
      st.tree, st.unshown = true, loading[buf]
      apply(buf, st)
    end
  elseif st and st.tree then
    st.tree = nil
    if next(st.answers) == nil then
      states[buf] = nil
      update(buf)
    else
      -- (a server has answered for it, and was passed over until now:
      -- what it said folds the buffer from here on)
      apply(buf, st)
    end
  end
end

--- Set up late, with servers already there: no LspAttach is coming for
--- the buffers they have.
local function attach_those_there()
  for _, client in ipairs(vim.lsp.get_clients()) do
    for buf in pairs(client.attached_buffers) do
      local st = states[buf]
      if api.nvim_buf_is_loaded(buf) and not (st and st.answers[client.id]) then
        attach(buf, client)
      end
    end
  end
end

--- A change of text has been told to a server: ask it for the folds of
--- the text as it is now.
local function told(ev)
  local m = ev.data.method
  if m ~= "textDocument/didChange" and m ~= "textDocument/didOpen" then
    return
  end
  local client = vim.lsp.get_client_by_id(ev.data.client_id)
  if not client then
    return
  end
  -- (the buffer is the document the server was told of. The event's own
  -- buffer is the current one on Neovim 0.11, whichever buffer changed:
  -- a file changed while another is current would keep its old folds.
  -- Where the event's buffer need not be that document, it is looked for
  -- among the client's buffers and not by its name: a buffer with no
  -- name cannot be found by one, and has the same address to a server as
  -- every other such buffer. Of several with one address, the one told
  -- of is at the version the notification names.)
  local document = ev.data.params and ev.data.params.textDocument
  local uri = document and document.uri
  local bufs = { ev.buf }
  if uri and (vim.fn.has("nvim-0.12") == 0 or vim.uri_from_bufnr(ev.buf) ~= uri) then
    local same = {}
    for buf in pairs(client.attached_buffers or {}) do
      if api.nvim_buf_is_valid(buf) and vim.uri_from_bufnr(buf) == uri then
        same[#same + 1] = buf
      end
    end
    bufs = vim.tbl_filter(function(buf)
      return #same == 1 or vim.lsp.util.buf_versions[buf] == document.version
    end, same)
    bufs = #bufs > 0 and bufs or same
  end
  for _, buf in ipairs(bufs) do
    if states[buf] and supports(client, buf) then
      ask(buf, client)
    end
  end
end

--- A server has left the buffer: without its folds from here on, and
--- without any if it was the last that folded it.
local function left(ev)
  local st, leaving = states[ev.buf], vim.lsp.get_client_by_id(ev.data.client_id)
  if not st or (leaving and not supports(leaving, ev.buf)) then
    return -- no server folds here, or none of them this server's
  end
  st.answers[ev.data.client_id] = nil
  for _, c in ipairs(vim.lsp.get_clients({ bufnr = ev.buf })) do
    if c.id ~= ev.data.client_id and supports(c, ev.buf) then
      -- another server still folds the buffer: its ranges alone, now
      vim.schedule(function()
        if states[ev.buf] == st and api.nvim_buf_is_loaded(ev.buf) then
          apply(ev.buf, st)
        end
      end)
      return
    end
  end
  if st.tree then
    -- (its own regions fold it still: they alone, now)
    vim.schedule(function()
      if states[ev.buf] == st and api.nvim_buf_is_loaded(ev.buf) then
        apply(ev.buf, st)
      end
    end)
    return
  end
  if api.nvim_buf_is_loaded(ev.buf) then
    gone[ev.buf] = { text = text_of(ev.buf), closed = folds.snapshot(ev.buf) }
  end
  states[ev.buf] = nil -- back to treesitter's folds
  vim.schedule(function()
    if api.nvim_buf_is_valid(ev.buf) then
      update(ev.buf)
    end
  end)
end

--- A buffer whose first answer came while no window showed it is shown:
--- its imports are closed now.
local function shown(ev)
  loading[ev.buf] = nil
  local st = states[ev.buf]
  if st and (st.unshown or not autofolded[ev.buf]) then
    vim.schedule(function()
      if not api.nvim_buf_is_valid(ev.buf) then
        return
      elseif states[ev.buf] == st and st.unshown then
        -- (regions read from a syntax tree before any window showed the
        -- buffer the plugin's way: this is their first rebuild, with
        -- what goes with one: kept folds closed, imports closed)
        st.unshown = nil
        update(ev.buf, st)
      else
        autofold(ev.buf)
      end
    end)
  end
end

function M.setup()
  -- another filetype, another parser; and a buffer's number may be used
  -- again once it is wiped
  local expression = api.nvim_create_augroup("crease_expression", { clear = true })
  api.nvim_create_autocmd({ "FileType", "BufWipeout" }, {
    group = expression,
    callback = function(ev)
      treesitter[ev.buf] = nil
      if ev.event == "FileType" then
        grown(ev.buf)
      end
    end,
  })
  -- (a fold the toggle made of a run of branches, opened since: gone;
  -- and what a fold command of Vim's own left of a range, put right)
  folds.fold_read = toggle.read
  api.nvim_create_autocmd("SafeState", { group = expression, callback = toggle.settle })
  -- Vim does not work an expression's folds out again when Insert mode is
  -- left, as it does those of its own indent method: a line typed in
  -- keeps the level it had while it was blank, or has none. Where the
  -- levels are by indentation, they are worked out for the lines that
  -- were typed in, and what they make is left open as Vim's own method
  -- leaves it. (A server's levels follow its next answer; treesitter's
  -- are Neovim's own to bring up to date: see below.)
  api.nvim_create_autocmd("InsertLeave", {
    group = expression,
    callback = function(ev)
      local first, last = vim.fn.line("'["), vim.fn.line("']")
      if expr.source(ev.buf) ~= "indent" or first < 1 or last < first then
        return
      end
      for _, win in ipairs(vim.fn.win_findbuf(ev.buf)) do
        if expr.folds(win) then
          windows.worked_out(win, ev.buf, first - 1, last)
        end
      end
    end,
  })
  -- Neovim brings treesitter's fold levels up to date when the buffer's
  -- tree is read again, and has it read itself only where lines came or
  -- went. After a change inside a line they follow whoever reads the tree
  -- next: treesitter's highlighting, at the next draw. Where there is none
  -- the tree is read here as the text changes (what was typed in Insert
  -- mode, when that is left), or a region the change unmade and its
  -- undoing made again would stay unfolded.
  api.nvim_create_autocmd("TextChanged", {
    group = expression,
    callback = function(ev)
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
    end,
  })
  -- a window told to fold another way asks the expression no more, until
  -- it does
  api.nvim_create_autocmd("OptionSet", {
    group = expression,
    pattern = { "foldmethod", "foldexpr" },
    callback = function()
      expr.asked[api.nvim_get_current_win()] = nil
    end,
  })
  api.nvim_create_autocmd("WinClosed", {
    group = expression,
    callback = function(ev)
      expr.asked[tonumber(ev.match)] = nil
    end,
  })
  -- a buffer loaded again is a file opened again
  api.nvim_create_autocmd({ "BufUnload", "BufWipeout" }, {
    group = expression,
    callback = function(ev)
      autofolded[ev.buf], gone[ev.buf], reread[ev.buf], loading[ev.buf] = nil, nil, nil, nil
    end,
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
  api.nvim_create_autocmd("BufWinEnter", { group = group, callback = shown })
  api.nvim_create_autocmd({ "BufReadPre", "BufNewFile" }, {
    group = group,
    callback = function(ev)
      loading[ev.buf] = true
    end,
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
    callback = function(ev)
      local client = vim.lsp.get_client_by_id(ev.data.client_id)
      if client then
        attach(ev.buf, client)
      end
    end,
  })
  attach_those_there()
  api.nvim_create_autocmd("LspNotify", { group = group, callback = told })
  api.nvim_create_autocmd("LspDetach", { group = group, callback = left })
end

return M
