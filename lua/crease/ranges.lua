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
-- Server ranges are normalised (M.normalize) in stages:
--  1. grow: servers follow VS Code's convention and stop a range one line
--     short so the closing bracket stays visible (`}`, `});`, `}, log)`,
--     `</div>`); the closer joins the fold. Keyword blocks close the same
--     way (Lua's `end`, a shell's `fi`). An opening tag's attribute list
--     grows into the tag itself (`<Hero` ... `/>`).
--  2. heads and bodies: a statement whose body starts lines later gets a
--     range for its wrapped head (`if self` ... `{`); a range whose head is
--     its own range gets one for the body (`>` ... `</a>`, `) -> R {` ... `}`).
--  3. chains: neighbours that share a line (if / else if / else,
--     parameters / body) also get one range covering all of them.
--
-- Neighbours then share lines (`) -> R {`, `} else {`, `>`), and Vim gives
-- a line to one fold. M.resolve hands each shared line to one of the two,
-- as an owners table says, and M.levels turns what is left into the levels
-- the fold expression returns. The owner is decided when a fold is made
-- (M.fold): fold the if branch and it reads `if x { ... } else {`; fold the
-- else branch instead and it reads `} else { ... }` with the if body open.
-- When the neighbour is already closed, the fold grows to the chain:
-- `if x { ... } else { ... }`, `fn f( ... ) -> R { ... }`.
--
-- Beyond that nothing closes a fold by itself: imports close when a file
-- opens (JetBrains does the same), and a fold Vim creates closed after an
-- edit (it does, whenever another fold is closed) is opened again.
local config = require("crease.config")
local folds = require("crease.folds")
local guard = require("crease.guard")
local languages = require("crease.languages")

local M = {}

local api = vim.api

---@class crease.Range 0-based rows, closer included
---@field s integer
---@field e integer
---@field kind? string
---@field fresh true? Vim has not been shown this range's fold yet

---@class crease.State
---@field ranges crease.Range[]? the server's ranges, normalised; neighbours may share a line
---@field owners table<integer, "start"|"end"> who gets a shared row: the range starting or the one ending there
---@field levels table<integer, { [1]: integer, [2]: string? }>? row -> level and ">" where a fold starts, from the resolved ranges
---@field moved true? lines have come or gone since the levels were worked out
---@field answers table<integer, lsp.FoldingRange[]> each server's last answer, by client id, as far as usable; moved with the lines since
---@field edits integer how many changes the text has seen: an answer asked for before the last one is for another text

local states = {} ---@type table<integer, crease.State>

-- normalisation ---------------------------------------------------------------

--- The line without string literals and line comments, so brackets inside
--- them don't count.
local function code(text)
  text = text:gsub('"[^"]*"', '""'):gsub("`[^`]*`", "``"):gsub("'.'", "''")
  return (text:gsub("//.*$", ""))
end

--- The word a line starts with, when it is one.
local function leading_word(text)
  return text:match("^%s*(%a+)%f[%A]")
end

--- The closing bracket a line starts with, if any, or the closing
--- keyword (`end`, `elseif`) of the filetype's blocks.
local function leading_closer(text, kw)
  local bracket = text:match("^%s*([%)%]}])")
  if bracket or not kw then
    return bracket
  end
  local word = leading_word(text)
  return word and kw.lead[word] and word or nil
end

--- The closing keyword the line starts with in the filetype's blocks
--- (`end`, `fi`, an `elseif`), for the fold line's closer.
function M.closing_keyword(text, filetype)
  local kw = languages.keywords(filetype)
  if not kw then
    return nil
  end
  local word = leading_word(text)
  return word and kw.lead[word] and word or nil
end

--- The tag a line closes, if it starts with one: the name for `</div>`,
--- "" for a fragment's `</>` or a self-closing `/>`.
local function closing_tag(text)
  local name = text:match("^%s*</([%w%.%-_]*)>")
  if name then
    return name
  end
  if text:match("^%s*/>") then
    return ""
  end
end

--- The tag a line opens, if it starts with one (`<div`, `<Foo.Bar`, `<`).
local function opening_tag(text)
  return text:match("^%s*<([%w%.%-_]*)")
end

--- A line that only ends an opening tag whose attributes wrapped: `>` or
--- `/>` (with whatever follows).
local function tag_end(text)
  return text:match("^%s*/?>") ~= nil
end

--- Openers minus closers over the range's lines (0-based rows), ignoring
--- closers before the first opener on the first line (`} else {`,
--- `}).catch(() => {`): positive means the range hasn't closed yet.
local function balance(lines, first, last, kw)
  local net = 0
  for row = first, last do
    local text = code(lines[row + 1] or "")
    if row == first then
      text = text:gsub("^[^%(%[{]*", function(pre)
        return (pre:gsub("[%)%]}]", ""))
      end)
    end
    for ch in text:gmatch("[%(%[{%)%]}]") do
      net = net + ((ch == "(" or ch == "[" or ch == "{") and 1 or -1)
    end
    if kw then
      for word in text:gmatch("%f[%a]%a+%f[%A]") do
        if kw.open[word] then
          net = net + 1
        elseif kw.close[word] then
          net = net - 1
        end
      end
    end
  end
  return net
end

--- Whether the line opens a keyword block it doesn't close (`if x then`,
--- `function f()`, `else`), in the filetype's blocks.
function M.opens_block(text, filetype)
  local kw = languages.keywords(filetype)
  return kw ~= nil and balance({ text }, 0, 0, kw) > 0
end

local function by_start(a, b)
  if a.s ~= b.s then
    return a.s < b.s
  end
  return a.e > b.e
end

--- Ranges indexed by one of their rows ("s" or "e").
local function index_by(list, field)
  local by = {} ---@type table<integer, crease.Range[]>
  for _, r in ipairs(list) do
    by[r[field]] = by[r[field]] or {}
    table.insert(by[r[field]], r)
  end
  return by
end

--- Stage 1: a range that stops short of its closer grows onto the closer's
--- line; the attribute list of a wrapped opening tag grows into the tag.
local function grow(list, lines, kw)
  for _, r in ipairs(list) do
    local n = r.e + 1
    local text = lines[n + 1] -- nil past the last line: nothing to grow onto
    local head = lines[r.s + 1] or ""
    local grows = false
    if text and leading_closer(text, kw) and balance(lines, r.s, r.e, kw) > 0 then
      grows = true -- `}`, `});`, `}, log)`, `).bar()`: the closer joins the fold
    elseif text and r.kind == "comment" and text:match("^%s*%*/") and head:match("^%s*/%*") then
      grows = true -- clangd stops a block comment short of its ` */`
    elseif text and closing_tag(text) then
      -- `</div>` after an element that opened on the range's first line,
      -- `/>` after a self-closing one, `</>` after a fragment
      local closed = closing_tag(text)
      grows = opening_tag(head) ~= nil and (closed == "" or closed == opening_tag(head))
    end
    if text and tag_end(text) and not opening_tag(head) and r.s > 0 then
      -- `<Hero` / attrs / `/>`: the server folds the attributes alone; fold
      -- the tag instead, from `<Hero` through its `/>` or `>`
      local above = lines[r.s] or ""
      if opening_tag(above) and not above:find(">", 1, true) then
        r.s = r.s - 1
        grows = true
      end
    end
    if grows then
      r.e = n
    end
  end
end

--- Stage 3: one range per chain of neighbours sharing a line.
local function chains(list)
  local starts = index_by(list, "s")
  local function chain_end(r, seen)
    local e = r.e
    for _, b in ipairs(starts[r.e] or {}) do
      if b ~= r and b.s ~= r.s and not seen[b] then
        seen[b] = true
        e = math.max(e, chain_end(b, seen))
      end
    end
    return e
  end
  local out = {}
  for _, r in ipairs(list) do
    local e = chain_end(r, { [r] = true })
    if e > r.e then
      out[#out + 1] = { s = r.s, e = e }
    end
  end
  return out
end

--- Stage 2: the wrapped head of a statement whose body ends with it
--- (`if self` ... `{`), and the body of a range whose head is its own range
--- from the same line (`>` ... `</a>`), each through the line they share.
local function heads_and_bodies(list, lines, kw)
  local out = {}
  local ends, starts = index_by(list, "e"), index_by(list, "s")
  for _, r in ipairs(list) do
    -- a head exists only where the shared last line is a closer's (a
    -- YAML block ending on its child's last line shares nothing)
    local last = lines[r.e + 1] or ""
    if leading_closer(last, kw) or closing_tag(last) then
      for _, b in ipairs(ends[r.e]) do
        if b ~= r and b.s >= r.s + 2 then
          out[#out + 1] = { s = r.s, e = b.s }
        end
      end
    end
    for _, t in ipairs(starts[r.s]) do
      if t ~= r and t.e < r.e and t.e > t.s then
        out[#out + 1] = { s = t.e, e = r.e }
      end
    end
  end
  return out
end

--- Server folding ranges, normalised (see the stages above): each runs
--- through its closer, chains and wrapped heads/bodies have ranges of
--- their own, neighbours may share a line. Sorted, no duplicates.
---@param ranges lsp.FoldingRange[]
---@param lines string[] the buffer's lines
---@param filetype? string for the keyword-delimited languages
---@return crease.Range[]
function M.normalize(ranges, lines, filetype)
  local kw = languages.keywords(filetype)
  local list = {}
  for _, r in ipairs(ranges) do
    if r.endLine > r.startLine then
      list[#list + 1] = { s = r.startLine, e = r.endLine, kind = r.kind }
    end
  end
  grow(list, lines, kw)
  -- heads and bodies before chains: derived from a chain, a "head" would
  -- be its first links (`if ... } else if ... {`), which overlaps the chain
  -- of its last links, and Vim can't hold overlapping folds
  vim.list_extend(list, heads_and_bodies(list, lines, kw))
  vim.list_extend(list, chains(list))
  local out, seen = {}, {}
  for _, r in ipairs(list) do
    local key = r.s .. ":" .. r.e
    if not seen[key] then
      seen[key] = true
      out[#out + 1] = { s = r.s, e = r.e, kind = r.kind }
    end
  end
  table.sort(out, by_start)
  return out
end

--- The ranges as folds Vim can hold: every shared row goes to the range
--- the owners table names (the one ending there unless told otherwise),
--- and the other one gives up that row.
---@param ranges crease.Range[]
---@param owners table<integer, "start"|"end">
---@return crease.Range[]
function M.resolve(ranges, owners)
  local ends, starts = {}, {}
  for _, r in ipairs(ranges) do
    ends[r.e] = true
    starts[r.s] = true
  end
  local out, seen = {}, {}
  for _, r in ipairs(ranges) do
    local s, e = r.s, r.e
    if starts[e] and owners[e] == "start" then
      e = e - 1 -- the range starting on our last row owns it
    end
    if ends[s] and owners[s] ~= "start" then
      s = s + 1 -- the range ending on our first row owns it
    end
    local key = s .. ":" .. e
    if e > s and not seen[key] then
      seen[key] = true
      out[#out + 1] = { s = s, e = e, kind = r.kind }
    end
  end
  return out
end

--- Fold levels per row, in 'foldexpr' terms: the level, ">" where a fold
--- starts, and "<" where one ends and Vim couldn't tell otherwise. Vim ends
--- an unmarked fold when the level drops, but a "<" line ends every deeper
--- fold still open there too, pulling it onto that line. So a fold's end
--- is marked when the next row is as deep or deeper (the parameters end,
--- the body and its first statement start) or is itself marked, and
--- otherwise left to the drop, since a "<" can only name one level and
--- would drag an unmarked outer fold along.
---@param ranges crease.Range[] resolved: no two share a row
function M.levels(ranges)
  local levels, ending, last = {}, {}, 0
  for _, r in ipairs(ranges) do
    for row = r.s, r.e do
      local l = levels[row] or { 0 }
      l[1] = l[1] + 1
      levels[row] = l
    end
    ending[r.e] = (ending[r.e] or 0) + 1
    last = math.max(last, r.e)
  end
  local next_marked = false
  for row = last, 0, -1 do
    local marked = false
    if ending[row] then
      -- a row ending several folds (`}` closing an else and its if/else
      -- chain) is marked at the shallowest of them: a "<" ends every
      -- deeper fold on the row too, and the row's level is that one's
      local level = levels[row][1] - ending[row] + 1
      local next_row = levels[row + 1]
      marked = next_marked or (next_row ~= nil and next_row[1] >= level)
      if marked then
        levels[row][1] = level
        levels[row][2] = "<"
      end
    end
    next_marked = marked
  end
  for _, r in ipairs(ranges) do
    levels[r.s][2] = ">"
  end
  return levels
end

local function relevel(st)
  st.levels, st.moved = M.levels(M.resolve(st.ranges, st.owners)), nil
end

-- the fold expression -----------------------------------------------------------

local function indent_level(lnum)
  if vim.fn.getline(lnum):match("^%s*$") then
    return "-1"
  end
  return tostring(math.floor(vim.fn.indent(lnum) / vim.fn.shiftwidth()))
end

--- Whether treesitter can fold each buffer asked about so far: a parser
--- for its filetype, and a folds query for that parser. The fold expression
--- asks once per line, so the answer is kept until the filetype changes.
local treesitter = {} ---@type table<integer, boolean>

local function treesitter_folds(buf)
  local known = treesitter[buf]
  if known == nil then
    local filetype = vim.bo[buf].filetype
    local lang = filetype ~= "" and vim.treesitter.language.get_lang(filetype) or nil
    known = lang ~= nil and vim.treesitter.language.add(lang) == true and vim.treesitter.query.get(lang, "folds") ~= nil
    treesitter[buf] = known
  end
  return known
end

local function level(lnum)
  local buf = api.nvim_get_current_buf()
  local st = states[buf]
  if st and st.levels then
    if st.moved then
      relevel(st) -- lines came or went since the levels were worked out
    end
    local l = st.levels[lnum - 1]
    return l and ((l[2] or "") .. l[1]) or "0"
  end
  local sources = config.options.sources
  if sources.treesitter and treesitter_folds(buf) then
    return vim.treesitter.foldexpr(lnum)
  end
  return sources.indent and indent_level(lnum) or "0"
end

--- 'foldexpr': server levels, else treesitter's, else indentation, as far
--- as the `sources` option allows. An error in here would be swallowed by
--- Neovim and leave a file without folds and without a word: it is kept
--- for :checkhealth, said once, and the line gets level 0.
function M.foldexpr(lnum)
  return guard.call("the fold expression", "0", level, lnum or vim.v.lnum)
end

--- The buffer's state, 0 meaning the current buffer.
local function state_of(buf)
  if not buf or buf == 0 then
    buf = api.nvim_get_current_buf()
  end
  return states[buf]
end

--- The buffer's normalised server ranges, 1-based `{ start, stop }` pairs
--- (for tests and :lua inspection); nil without server folds.
function M.ranges(buf)
  local st = state_of(buf)
  if not (st and st.levels) then -- (ranges kept while someone types fold nothing yet)
    return nil
  end
  return vim.tbl_map(function(r)
    return { r.s + 1, r.e + 1 }
  end, st.ranges)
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

-- keeping the levels current ------------------------------------------------------

--- Re-evaluate the folds in every window showing the buffer. Only what was
--- closed before stays closed: Vim creates a fold that appears after an
--- edit *closed* whenever any other fold in the buffer is closed (a plain
--- Vim quirk: the auto-folded imports were enough), so anything newly
--- closed by the update is opened again.
--- Have Vim work a window's folds out again, every line. Neovim's own
--- function for this is not public. Should it go, or change, setting the
--- fold method again has Vim do the same work (7 ms on 5,000 lines,
--- either way).
---@param top? integer the rows to work out again, the last one not included; every row if not given
---@param bottom? integer
local function reevaluate(win, buf, top, bottom)
  if not pcall(vim._foldupdate, win, top or 0, bottom or api.nvim_buf_line_count(buf)) then
    api.nvim_win_call(win, function()
      vim.cmd("noautocmd setlocal foldmethod=expr")
    end)
  end
end

--- The folds Vim is about to be shown for the first time, by their lines.
---@return { [1]: integer, [2]: integer }[]
local function fresh_folds(st)
  local out = {}
  if not (st and st.ranges and st.levels) then
    return out
  end
  -- (who has a shared row, as M.resolve deals them out)
  local ends, starts = {}, {}
  for _, r in ipairs(st.ranges) do
    ends[r.e], starts[r.s] = true, true
  end
  for _, r in ipairs(st.ranges) do
    if r.fresh then
      local s, e = r.s, r.e
      if starts[e] and st.owners[e] == "start" then
        e = e - 1
      end
      if ends[s] and st.owners[s] ~= "start" then
        s = s + 1
      end
      if e > s then
        out[#out + 1] = { s + 1, e + 1 }
      end
    end
  end
  return out
end

--- In the current window, between two lines: open the folds that are new
--- (`fresh`) where they lie inside a closed fold. Vim makes a new fold
--- closed there, as it does wherever another fold is closed, and a closed
--- fold hides what is closed inside it: the fold that holds one is opened,
--- seen to, and closed as it was.
local function open_fresh(fresh, first, last)
  local line = first
  while line <= last do
    local s = vim.fn.foldclosed(line)
    if s == -1 then
      line = line + 1
    else
      local e = vim.fn.foldclosedend(line)
      local new, holds = false, false
      for _, f in ipairs(fresh) do
        if f[1] == s and f[2] == e then
          new = true
        elseif f[1] >= s and f[2] <= e then
          holds = true
        end
      end
      if not (new or holds) then
        line = e + 1
      else
        vim.cmd(("silent! %dfoldopen"):format(s))
        if vim.fn.foldclosed(s) == s and vim.fn.foldclosedend(s) == e then
          line = e + 1 -- it would not open
        elseif not new then
          open_fresh(fresh, s, e)
          folds.close_exact(s, e)
          line = e + 1
        end
        -- (a new fold stays open, and the same line is looked at again:
        -- what is inside it may be closed as well)
      end
    end
  end
end

---@param buf integer
local function foldupdate(buf)
  local fresh = fresh_folds(states[buf])
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    if vim.wo[win].foldmethod == "expr" then
      local before = folds.closed_set(win)
      reevaluate(win, buf)
      api.nvim_win_call(win, function()
        for _ = 1, 10 do -- opening one may reveal another closed inside it
          local opened = false
          for key in pairs(folds.closed_set(win)) do
            if not before[key] then
              vim.cmd(("silent! %sfoldopen"):format(key:match("^(%d+):")))
              opened = true
            end
          end
          if not opened then
            break
          end
        end
        -- and the reverse: a fold that was closed and still spans the same
        -- lines comes out of the rebuild closed (a rebuild right after
        -- insert mode re-created it open)
        local after = folds.closed_set(win)
        for key in pairs(before) do
          if not after[key] then
            local s, e = key:match("^(%d+):(%d+)$")
            folds.close_exact(tonumber(s), tonumber(e))
          end
        end
        -- (not at fold level 0, where every fold is to be closed: `zM`)
        if #fresh > 0 and vim.wo.foldlevel > 0 and next(folds.closed_set(win)) then
          open_fresh(fresh, 1, api.nvim_buf_line_count(buf))
        end
      end)
    end
  end
end

local autofold ---@type fun(buf: integer)

--- What was closed in a buffer when its last folding server left, and the
--- text it was closed in.
local gone = {} ---@type table<integer, { text: string, closed: table<integer, crease.Fold[]> }>

local function text_of(buf)
  return vim.fn.sha256(table.concat(api.nvim_buf_get_lines(buf, 0, -1, false), "\n"))
end

--- Rebuild the buffer's folds. For a state's first answer (`first`), which
--- replaces treesitter's folds with the server's: keep what is closed
--- across the rebuild, say that it happened, for whoever has saved folds
--- that had no matching fold until now, and close the imports.
---@param buf integer
---@param first? crease.State
local function rebuild(buf, first)
  local closed
  -- (the server may have gone, or taken its answer back, while this waited)
  if first and states[buf] == first and first.ranges then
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
    api.nvim_exec_autocmds("User", { pattern = "CreaseRebuilt", modeline = false, data = { buf = buf } })
    autofold(buf)
  end
end

local waiting = {} ---@type table<integer, crease.State|true> buffers whose rebuild waits for typing to end; a state: for its first answer

--- Vim rebuilds no folds in Insert or Replace mode, in any window.
local function typing()
  return api.nvim_get_mode().mode:match("^[iR]") ~= nil
end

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
    callback = function()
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
    end,
  })
end

--- Close a fold that has no line of its own, in the current window: the
--- chain of an if and its else, every line of which lies in a branch.
--- `foldclose` closes the innermost open fold at a line, so no line gets to
--- the chain. For a moment the chain is given its last line: Vim is told
--- that line lies one fold less deep, the chain is closed by it, and the
--- line goes back to the branch it belongs to. What is open or closed
--- inside the chain stays as it was. (Closing a branch first and then its
--- parent would do too, and leave that branch closed inside.)
---@param start integer 1-based
---@param stop integer
---@return boolean
local function reach(start, stop)
  local win, buf = api.nvim_get_current_win(), api.nvim_get_current_buf()
  local st = states[buf]
  if not (st and st.levels) or typing() or vim.wo.foldmethod ~= "expr" then
    return false
  end
  if st.moved then
    relevel(st)
  end
  -- is it a fold at all, and how deep
  local depth, found = 0, false
  for _, r in ipairs(M.resolve(st.ranges, st.owners)) do
    if r.s <= start - 1 and r.e >= stop - 1 then
      depth = depth + 1
      found = found or (r.s == start - 1 and r.e == stop - 1)
    end
  end
  if not found then
    return false
  end
  local was, was_end = vim.fn.foldclosed(stop), vim.fn.foldclosedend(stop)
  local real = st.levels[stop - 1]
  st.levels[stop - 1] = { depth }
  reevaluate(win, buf, start - 1, stop)
  vim.cmd(("silent! %dfoldclose"):format(stop))
  st.levels[stop - 1] = real
  reevaluate(win, buf, start - 1, stop)
  local s, e = vim.fn.foldclosed(start), vim.fn.foldclosedend(start)
  if s == start and e == stop then
    return true
  elseif vim.fn.foldclosed(stop) ~= was or vim.fn.foldclosedend(stop) ~= was_end then
    vim.cmd(("silent! %dfoldopen"):format(stop)) -- something else closed: undo
  end
  return false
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

-- fold kinds closed when a file opens, as JetBrains collapses imports
local autofold_kinds = { imports = true }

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
    if api.nvim_win_get_config(win).relative == "" then
      autofolded[buf] = true -- (with the switch off too: switched on later, it is for files opened after)
    end
    if api.nvim_win_get_config(win).relative == "" and config.options.close_imports then
      api.nvim_win_call(win, function()
        for _, r in ipairs(st.ranges) do
          if r.kind and autofold_kinds[r.kind] then
            local s, e = M.fold(buf, win, r.s, r.e)
            if s then
              folds.close_exact(s, e)
            end
          end
        end
      end)
    end
  end
end

--- The rows each capture of the query spans, 0-based and sorted; a node
--- ending at column 0 ends on the row before.
local function captured_rows(buf, parser, lang, query_text)
  local ok, query = pcall(vim.treesitter.query.parse, lang, query_text)
  if not ok then
    return {}
  end
  local out = {}
  for _, tree in ipairs(parser:trees()) do
    for _, node in query:iter_captures(tree:root(), buf) do
      local s, _, e, ecol = node:range()
      if ecol == 0 then
        e = e - 1
      end
      out[#out + 1] = { s = s, e = e }
    end
  end
  table.sort(out, function(a, b)
    return a.s < b.s
  end)
  return out
end

local function treesitter_ranges(buf)
  local ok, parser = pcall(vim.treesitter.get_parser, buf, nil, { error = false })
  if not ok or not parser then
    return {}
  end
  local lang = parser:lang()
  local spec = languages.supplement(lang)
  if not spec then
    return {}
  end
  parser:parse(true)
  local out = {}
  if spec.nodes then
    for _, r in ipairs(captured_rows(buf, parser, lang, spec.nodes)) do
      if r.e > r.s then
        out[#out + 1] = { startLine = r.s, endLine = r.e }
      end
    end
  end
  if spec.runs then
    local runs, run = {}, nil
    for _, r in ipairs(captured_rows(buf, parser, lang, spec.runs.query)) do
      if run and r.s == run.e + 1 then
        run.e = r.e
      else
        run = { s = r.s, e = r.e }
        runs[#runs + 1] = run
      end
    end
    for _, r in ipairs(runs) do
      if r.e > r.s then
        out[#out + 1] = { startLine = r.s, endLine = r.e, kind = spec.runs.kind }
      end
    end
  end
  return out
end

--- What a server sent, as far as it can be used: rows that are whole
--- numbers, starting inside the buffer. A range that runs past the last
--- line ends on it. (The normaliser drops a range that ends before it
--- starts, and trusts the rest of what it is given.)
---@param sent any
---@param count integer the buffer's lines
---@return lsp.FoldingRange[]
local function usable(sent, count)
  local out = {}
  for _, r in ipairs(type(sent) == "table" and sent or {}) do
    local s, e = type(r) == "table" and r.startLine, type(r) == "table" and r.endLine
    local rows = type(s) == "number" and type(e) == "number" and s % 1 == 0 and e % 1 == 0
    if rows and s >= 0 and s < count then
      out[#out + 1] = {
        startLine = s,
        endLine = math.min(e, count - 1),
        kind = type(r.kind) == "string" and r.kind or nil,
      }
    end
  end
  return out
end

--- The servers' answers as they stand, made into the buffer's folds.
local function apply(buf, st)
  local ids = vim.tbl_keys(st.answers)
  table.sort(ids)
  local ranges = {}
  for _, id in ipairs(ids) do
    vim.list_extend(ranges, st.answers[id])
  end
  if #ranges > 0 then -- (what treesitter adds, it adds to a server's folds)
    vim.list_extend(ranges, treesitter_ranges(buf))
  end
  local first = st.levels == nil
  if #ranges == 0 then
    -- nothing from any server (taplo answers so): treesitter's folds
    -- stay, or come back if a server had folded the buffer until now
    st.ranges, st.levels, st.moved, st.owners = nil, nil, nil, {}
    if not first then
      update(buf)
    end
    return
  end
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local shown = {} ---@type table<string, crease.Range> the ranges there were, by their rows
  for _, r in ipairs(st.ranges or {}) do
    shown[r.s .. ":" .. r.e] = r
  end
  st.ranges = M.normalize(ranges, lines, vim.bo[buf].filetype)
  for _, r in ipairs(st.ranges) do
    local was = shown[r.s .. ":" .. r.e]
    r.fresh = (was == nil or was.fresh) and true or nil -- not there before, or not shown to Vim yet
  end
  -- A first answer while someone types is kept, and moved with the lines,
  -- but folds nothing yet: Vim rebuilds no folds until the typing ends,
  -- and what is closed then is to be closed after.
  if not (first and typing()) then
    relevel(st)
  end
  update(buf, first and st or nil)
end

--- Ask a server for the buffer's folding ranges. Each server is asked and
--- heard by itself: one that is slow or fails holds nobody else up, and
--- what it said before stands until it says something new.
local function ask(buf, client)
  local st = states[buf]
  if not st or not api.nvim_buf_is_loaded(buf) then
    return
  end
  local edits = st.edits
  local params = { textDocument = vim.lsp.util.make_text_document_params(buf) }
  client:request("textDocument/foldingRange", params, function(err, result)
    if states[buf] ~= st or not api.nvim_buf_is_valid(buf) then
      return
    elseif not vim.lsp.buf_is_attached(buf, client.id) then
      return -- taken off the buffer since it was asked
    elseif st.edits ~= edits then
      return -- the text has changed since: the change's own request answers for it
    elseif err then
      return -- busy, cancelled, broken
    end
    st.answers[client.id] = usable(result, api.nvim_buf_line_count(buf)) -- (no ranges at all is an answer too)
    apply(buf, st)
  end, buf)
end

-- folding ------------------------------------------------------------------------

--- The smallest range holding the row, preferring one that starts on it.
local function range_at(st, row)
  local best
  for _, r in ipairs(st.ranges) do
    if r.s <= row and row <= r.e then
      local starts = r.s == row
      if not best or (starts and best.s ~= row) or (starts == (best.s == row) and r.e - r.s < best.e - best.s) then
        best = r
      end
    end
  end
  return best
end

--- The smallest range strictly containing r.
local function parent_of(st, r)
  local best
  for _, p in ipairs(st.ranges) do
    if p.s <= r.s and r.e <= p.e and (p.s < r.s or p.e > r.e) and (not best or p.e - p.s < best.e - best.s) then
      best = p
    end
  end
  return best
end

--- Make the fold for the range at rows s..e in the window: claim its shared
--- rows (so it reads `if x { ... } else {`, or `} else { ... }`), unless a
--- neighbour holding one is already closed: then the chain they both
--- belong to is the fold. Returns the 1-based lines of the fold to close,
--- or nil when the buffer has no server folds or no such range.
---@return integer? start, integer? stop
function M.fold(buf, win, s, e)
  if buf == 0 then
    buf = api.nvim_get_current_buf()
  end
  local st = state_of(buf)
  if not (st and st.levels) then
    return
  end
  local r
  for _, x in ipairs(st.ranges) do
    if x.s == s and x.e == e then
      r = x
      break
    end
  end
  if not r then
    return
  end
  local shared = {} ---@type table<integer, "start"|"end"> row -> what r is there
  for _, o in ipairs(st.ranges) do
    if o ~= r and o.s ~= r.s and o.e == r.s then
      shared[r.s] = "start"
    end
    if o ~= r and o.e ~= r.e and o.s == r.e then
      shared[r.e] = "end"
    end
  end
  local blocked = false
  api.nvim_win_call(win, function()
    for row in pairs(shared) do
      local closed = vim.fn.foldclosed(row + 1)
      if closed ~= -1 then
        -- a closed fold that neither contains the range nor lies inside
        -- it (a chain's own first link, closed) is the neighbour holding
        -- that row
        local cs, ce = closed - 1, vim.fn.foldclosedend(row + 1) - 1
        local contains, inside = cs <= r.s and ce >= r.e, cs >= r.s and ce <= r.e
        blocked = blocked or not (contains or inside)
      end
    end
  end)
  if blocked then
    local p = parent_of(st, r)
    if not p then
      return
    end
    return M.fold(buf, win, p.s, p.e)
  end
  local changed = false
  for row, who in pairs(shared) do
    if st.owners[row] ~= who then
      st.owners[row] = who
      changed = true
    end
  end
  if changed then
    relevel(st)
    foldupdate(buf)
  end
  return r.s + 1, r.e + 1
end

--- Open the closed fold at the cursor, else fold the region there.
function M.toggle()
  local buf, win = api.nvim_get_current_buf(), api.nvim_get_current_win()
  local lnum = api.nvim_win_get_cursor(win)[1]
  local st = states[buf]
  if not (st and st.levels) then
    vim.cmd("normal! za") -- treesitter's or indent folds: Vim's toggle
    return
  end
  -- as Vim's own `za` and `zc` do, folding a region switches folding on
  local off = not vim.wo.foldenable
  if off then
    vim.cmd("setlocal foldenable")
  end
  if vim.fn.foldclosed(lnum) ~= -1 then
    if not off then -- (switched on just now, the fold the cursor is in was closed all along)
      vim.cmd("normal! zo")
    end
    return
  end
  local r = range_at(st, lnum - 1)
  local s, e
  if r then
    s, e = M.fold(buf, win, r.s, r.e)
  end
  if not s then
    vim.notify("Nothing to fold here", vim.log.levels.INFO, { title = "Fold" })
    return
  end
  folds.close_exact(s, e)
end

local function supports(client, buf)
  return client:supports_method("textDocument/foldingRange", buf)
end

function M.setup()
  -- another filetype, another parser; and a buffer's number may be used
  -- again once it is wiped
  local expression = api.nvim_create_augroup("crease_expression", { clear = true })
  api.nvim_create_autocmd({ "FileType", "BufWipeout" }, {
    group = expression,
    callback = function(ev)
      treesitter[ev.buf] = nil
    end,
  })
  -- a buffer loaded again is a file opened again
  api.nvim_create_autocmd({ "BufUnload", "BufWipeout" }, {
    group = expression,
    callback = function(ev)
      autofolded[ev.buf], gone[ev.buf] = nil, nil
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
    return
  end
  --- A server that folds has the buffer: keep its ranges for it from here
  --- on, and ask for them.
  local function attach(buf, client)
    if not supports(client, buf) or vim.bo[buf].buftype ~= "" then
      return
    end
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
        end,
        on_reload = function() -- another text altogether
          if states[buf] == st then
            st.ranges, st.levels, st.moved, st.owners, st.answers = nil, nil, nil, {}, {}
            st.edits = st.edits + 1
          end
        end,
        on_detach = function()
          if states[buf] == st then
            states[buf] = nil
          end
        end,
      })
    end
    ask(buf, client)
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
  -- set up late, with servers already there: no LspAttach is coming for
  -- the buffers they have
  for _, client in ipairs(vim.lsp.get_clients()) do
    for buf in pairs(client.attached_buffers) do
      local st = states[buf]
      if api.nvim_buf_is_loaded(buf) and not (st and st.answers[client.id]) then
        attach(buf, client)
      end
    end
  end
  api.nvim_create_autocmd("LspNotify", {
    group = group,
    callback = function(ev)
      local m = ev.data.method
      if (m == "textDocument/didChange" or m == "textDocument/didOpen") and states[ev.buf] then
        local client = vim.lsp.get_client_by_id(ev.data.client_id)
        if client and supports(client, ev.buf) then
          ask(ev.buf, client)
        end
      end
    end,
  })
  api.nvim_create_autocmd("LspDetach", {
    group = group,
    callback = function(ev)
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
      if api.nvim_buf_is_loaded(ev.buf) then
        gone[ev.buf] = { text = text_of(ev.buf), closed = folds.snapshot(ev.buf) }
      end
      states[ev.buf] = nil -- back to treesitter's folds
      vim.schedule(function()
        if api.nvim_buf_is_valid(ev.buf) then
          update(ev.buf)
        end
      end)
    end,
  })
  -- a buffer whose first answer came while no window showed it
  api.nvim_create_autocmd("BufWinEnter", {
    group = group,
    callback = function(ev)
      if states[ev.buf] and not autofolded[ev.buf] then
        vim.schedule(function()
          if api.nvim_buf_is_valid(ev.buf) then
            autofold(ev.buf)
          end
        end)
      end
    end,
  })
end

return M
