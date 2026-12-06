-- The builder: a fold's first line, the lines it goes on with, the dots
-- for what is hidden and what closes it, as chunks.
local M = {}

local languages = require("crease.languages")
local normalise = require("crease.ranges.normalise")
local ranges = require("crease.ranges")
local chunks_of = require("crease.line.chunks")
local colours = require("crease.line.colours")
local shape = require("crease.line.shape")
local tree = require("crease.line.tree")
local slice, between, trimmed, dots = chunks_of.slice, chunks_of.between, chunks_of.trimmed, chunks_of.dots
local states = require("crease.ranges.state").states

--- The lines a build under way has had coloured, each with the extmarks
--- that were read on it then.
local reading ---@type { [1]: integer, [2]: table[] }[]?

--- A line of the buffer as chunks in its colours (colours.highlighted),
--- noted for the build under way.
local function highlighted(buf, lnum, line, dim)
  local chunks, hl, marks, over, plain = colours.highlighted(buf, lnum, line, dim)
  if reading then
    reading[#reading + 1] = { lnum, marks }
  end
  return chunks, hl, over, plain
end

--- What decorates a line of the buffer, by column (colours.decorated),
--- noted for the build under way.
local function decorated(buf, lnum, line)
  local over, marks = colours.decorated(buf, lnum, line)
  if reading then
    reading[#reading + 1] = { lnum, marks }
  end
  return over
end
local pairs_of, unmatched_openers, closer = shape.pairs_of, shape.unmatched_openers, shape.closer
local trailing_openers, hidden_brackets = shape.trailing_openers, shape.hidden_brackets
local continues, closes = shape.continues, shape.closes
local opening_line, tag_end_line, closing_line = tree.opening_line, tree.tag_end_line, tree.closing_line

---@class crease.line.Fold what the builder works on
---@field buf integer
---@field first integer 1-based first line
---@field last integer 1-based last line
---@field head string the first line's text
---@field foot string the last line's text
---@field filetype string
---@field line fun(lnum: integer): string
---@field chunks crease.line.Chunk[] the line being built

--- ` ... ` and the line, indent dropped, as the fold line's next segment.
--- Dots stand for lines that are hidden: where the line is the very next
--- after `after`, the one the fold line stands on, nothing is hidden
--- between the two. A blank stands for the line break then (`void f()`,
--- `{` reads `void f() {`), and nothing where the code would have none:
--- after an opening bracket (`f(`, `) {` reads `f() {`), before a closing
--- one (`2`, `), 3` reads `2), 3`) and before a member (`foo`, `.bar(`).
local function continue_with(f, lnum, dim, after)
  if after and lnum == after + 1 then
    local last, text = f.chunks[#f.chunks], f.line(lnum):match("^%s*(.*)$")
    local tight = (last and last[1]:match("[%({%[]%s*$")) or text:match("^[%)%]}]") or text:match("^%.[%a_]")
    if not tight then
      dots(f.chunks, " ")
    end
  else
    dots(f.chunks, " ... ")
  end
  vim.list_extend(f.chunks, trimmed(highlighted(f.buf, lnum, f.line(lnum), dim)))
end

--- A run of imports reads `import ...` / `use ...` / `#include ...`, as
--- JetBrains collapses it: no one line stands for the whole run. The
--- server says which folds are imports; a run treesitter folded (Python)
--- is import lines, a wrapped one's closer included. One wrapped import
--- keeps its `( ... )` shape, as do bracketed forms (`import (` to `)`);
--- a run whose first import wraps is a run all the same.
---@param f crease.line.Fold
---@return crease.line.Chunk[]?
local function imports(f)
  local function is_import(line)
    return line:match("^%s*import%f[%W]") ~= nil or line:match("^%s*from%f[%W]") ~= nil
  end
  local function import_run()
    if not is_import(f.head) then
      return false
    end
    local statements = 1
    for lnum = f.first + 1, f.last do
      local line = f.line(lnum)
      if is_import(line) then
        statements = statements + 1
      elseif not (line:match("^%s*[%)}]") or line:match("^%s+%S")) then
        return false
      end
    end
    return statements > 1
  end
  if ranges.kind(f.buf, f.first, f.last) ~= "imports" and not import_run() then
    return
  end
  local keyword = f.head:match("^%s*(#?%a+)")
  if not keyword then
    return
  end
  -- (a first line that ends in a bracket: one import that wraps, or a
  -- block of them, unless a later line begins as this one does)
  if select(2, trailing_openers(f.head, f.filetype)) then
    local indent, again = f.head:match("^%s*"), false
    for lnum = f.first + 1, f.last do
      local line = f.line(lnum)
      again = again or (line:match("^%s*") == indent and (line:match("^%s*(#?%a+)") == keyword or is_import(line)))
    end
    if not again then
      return
    end
  end
  local want = #f.head:match("^%s*") + #keyword
  vim.list_extend(f.chunks, between((highlighted(f.buf, f.first, f.head)), 1, want))
  f.chunks[#f.chunks + 1] = { " ...", "CreaseEllipsis" }
  return f.chunks
end

--- A block comment closes with `*/` the way a block closes with `}`:
--- `/**` to `*/` reads `/** ... */`, `/* note` to `*/` reads `/* note ... */`.
---@param f crease.line.Fold
---@return crease.line.Chunk[]?
local function block_comment(f)
  local open = f.head:find("/*", 1, true)
  local close = f.foot:find("%*/%s*$")
  if not (open and close) or f.head:find("*/", open + 2, true) then
    return
  end
  vim.list_extend(f.chunks, (highlighted(f.buf, f.first, f.head)))
  dots(f.chunks, " ... ")
  -- (from the `*/` to the last thing on the line that is not a blank)
  vim.list_extend(f.chunks, between((highlighted(f.buf, f.last, f.foot)), close, #f.foot:gsub("%s+$", "")))
  return f.chunks
end

--- The line, at the same indent, that closes the keyword block line `l`
--- opens (for an `if ... then`, its `elseif` / `else` / `end`), if it comes
--- before the fold's last line.
local function keyword_closing_line(f, l, text)
  if not normalise.opens_block(text, f.filetype) then
    return
  end
  local indent = text:match("^%s*")
  for n = l + 1, f.last - 1 do
    local candidate = f.line(n)
    if candidate:match("^%s*") == indent and normalise.closing_keyword(candidate, f.filetype) then
      return n
    end
  end
end

--- The line on which the statement that line `l` begins goes on to open
--- its block, where lines lie between: a condition wrapped before its
--- `then`, a loop's head before its `do`. It is the first line below at
--- the same indent, and it starts with that word. (Right under `l` it
--- hides nothing and `l` reads whole without it.)
local function keyword_head_line(f, l, text)
  if not normalise.keyword_blocks(f.filetype) then
    return
  end
  -- (a line that opens its block itself has no more head to come, and
  -- its whole body need not be read to learn that. A line that begins
  -- with the word of a branch may only seem to open one: a shell's
  -- `elif` counts as opening, with its `then` still lines below)
  if normalise.opens_block(text, f.filetype) and not normalise.closing_keyword(text, f.filetype) then
    return
  end
  local indent = text:match("^%s*")
  for n = l + 1, f.last - 1 do
    local candidate = f.line(n)
    if candidate:match("%S") and #candidate:match("^%s*") <= #indent then
      local rest = candidate:match("^%s*") == indent and normalise.ends_head(candidate, f.filetype)
      return rest and n > l + 1 and n or nil
    end
  end
end

--- The line on which the statement that line `l` begins goes on to open
--- its block, where its head wrapped before the bracket: a condition over
--- several lines, then `{` on a line of its own. It is the first line
--- below at the same indent, and a bracket is all it holds (a line of
--- prose may begin with one).
local function bracket_head_line(f, l, text)
  local indent = text:match("^%s*")
  for n = l + 1, f.last - 1 do
    local candidate = f.line(n)
    if candidate:match("%S") and #candidate:match("^%s*") <= #indent then
      return candidate:match("^%s*") == indent and candidate:match("^%s*[%({%[]%s*$") and n or nil
    end
  end
end

--- Whether a line that begins with a bracket is one of several things
--- inside the statement that line `l` begins, and no rest of that
--- statement: it stands deeper than `l`, and so does a line before it,
--- at its own indent (the set a `let` ends in, after `in`; a block among
--- the statements of a case clause). A body's brace stands at its
--- statement's indent, or deeper with nothing of its own depth before it.
local function among(f, l, opener)
  local indent = f.line(opener):match("^%s*")
  if not f.line(opener):match("^%s*[%({%[]") or #indent <= #f.line(l):match("^%s*") then
    return false
  end
  for n = l + 1, opener - 1 do
    if f.line(n):match("%S") and f.line(n):match("^%s*") == indent then
      return true
    end
  end
  return false
end

--- Walk the fold: the first line, then each line whose opener closes
--- *before* the fold's last line (a wrapped parameter list, a call
--- spanning lines, an if branch up to its `elseif`) followed by ` ... `
--- and the line that closes it, so that `fn send(`, `) -> R {`, `}` reads
--- `fn send( ... ) -> R { ... }`. Each segment's hidden brackets are dim:
--- the trailing openers, and the leading closers of a continuation.
--- Returns the last segment's line and text.
---@param f crease.line.Fold
local function walk(f)
  local lnum, line = f.first, f.head
  vim.list_extend(f.chunks, (highlighted(f.buf, lnum, line, hidden_brackets(line, false, f.filetype))))
  for _ = 1, 6 do
    local hides = select(2, trailing_openers(line, f.filetype)) ~= nil
    local goes_on, dim
    -- The folds inside the fold say where this stretch of it ends: the
    -- parameters on the line the body starts on, a branch on the line
    -- the next begins. They are there whenever a server folds the
    -- buffer, parser or no parser. (Only a line that begins by closing
    -- or opening something is one to go on with: a fold may end where a
    -- statement inside it begins, and that is no part of this line.)
    local inside = ranges.inside(f.buf, lnum, f.last)
    -- (a head that wrapped before the word that opens its block goes on
    -- with that word's line first: `if`, the condition, `then` reads
    -- `if ... then`, whatever fold ends further down)
    local wrapped = not hides and keyword_head_line(f, lnum, line) or nil
    if wrapped then
      goes_on, dim = wrapped, {}
    elseif inside and continues(f.line(inside), f.filetype) then
      goes_on, dim = inside, hidden_brackets(f.line(inside), hides, f.filetype)
    elseif not hides then
      -- an opening tag whose attributes wrap: elide them up to its `>`, so
      -- `<a`, `>`, `</a>` reads `<a ... > ... </a>`
      local tag_end = tag_end_line(f.buf, lnum, line)
      if tag_end and tag_end > lnum and tag_end < f.last then
        continue_with(f, tag_end, {}, lnum)
        lnum, line = tag_end, f.line(tag_end)
        break
      end
      -- a keyword block closed before the fold's end: the fold line goes
      -- on with the line that closes it, so a Lua if reads
      -- `if x then ... elseif y then ... else ... end`
      goes_on, dim = keyword_closing_line(f, lnum, line), {}
      -- or a head that wrapped before its bracket: the fold line goes on
      -- with the bracket's line, and from there through what follows
      -- (`} else if a`, `|| b`, `{` reads `} else if a ... { ... }`)
      if not goes_on then
        goes_on = bracket_head_line(f, lnum, line)
        dim = goes_on and hidden_brackets(f.line(goes_on), false, f.filetype) or dim
      end
    else
      -- no fold says: the syntax tree, for where the bracket closes
      local closes_on = closing_line(f.buf, lnum, #line:gsub("%s+$", ""))
      if closes_on and closes_on < f.last and closes_on > lnum then
        goes_on, dim = closes_on, hidden_brackets(f.line(closes_on), true, f.filetype)
      end
    end
    if not goes_on then
      break
    end
    continue_with(f, goes_on, dim, lnum)
    lnum, line = goes_on, f.line(goes_on)
  end
  return lnum, line
end

--- What closes the fold, of what its last line starts with, and what
--- follows that on the line. The fold line may have to go on with one
--- more line first: this does that, and says which line it stands on now.
---@param f crease.line.Fold
---@param lnum integer the walk's last line
---@param line string and its text
---@return string? closers, string? rest, integer lnum, string line
local function closing(f, lnum, line)
  local closers, rest = closer(f.foot, f.filetype)
  -- (a tag's `>` closes the tag the fold's first line opened, whatever
  -- line the fold line has gone on to by now)
  local opened = closers and closers:match("^/?>") and f.head or line
  if closers and not closes(opened, closers, f.filetype) then
    closers, rest = nil, nil
  end

  -- The last line may close something this line did not open, opened on
  -- a line in between (the syntax tree says which, or the folds do: the
  -- smallest fold that ends there).
  --  - A condition wrapped over lines before its `{`, a brace on a line
  --    of its own, the last call of a chain: that line is the rest of the
  --    statement this line begins, and the fold line goes on with it.
  --    `if self`, `{`, `}` reads `if self ... { ... }`.
  --  - This line leaves a bracket of its own open (`use(`, `if (a &&`):
  --    what the last line closes is inside it, and the fold line goes on
  --    with the line that opens it. `use( ... () => { ... }, [])`.
  --  - Else it is a statement inside a fold that nothing closes (a case
  --    clause that ends in an if): the bracket is that statement's, and
  --    the fold reads `case x: ...`, as its neighbours do.
  local open = unmatched_openers(line, f.filetype)
  local innermost = open[#open] and line:sub(open[#open], open[#open])
  local ccol = f.foot:find("[%)%]}]")
  -- (A tag's `>` at the end of its last attribute's line, behind that
  -- attribute's closers: `}}>`. With it they end the tag this line opens,
  -- whatever line opened them.)
  local ends_tag = f.foot:match("^%s*[%)%]}]+/?>%s*$") and line:match("^%s*<[%w%.%-_]") and not line:find(">", 1, true)
  if closers and ccol and not ends_tag and innermost ~= pairs_of[f.foot:sub(ccol, ccol)] then
    local opener, is_rest = opening_line(f.buf, f.last, ccol, lnum)
    if not opener then
      opener = select(2, ranges.inside(f.buf, lnum, f.last))
      -- (no tree to ask: a line that begins with a word begins a statement
      -- of its own, and so does a bracket that is one of several things
      -- inside, unless this line ends in what carries a statement on)
      is_rest = opener ~= nil
        and (
          (not f.line(opener):match("^%s*[%w_]") and not among(f, lnum, opener))
          or line:match("[&|,+%-*/=.\\]%s*$") ~= nil
          or line:match("=>%s*$") ~= nil
        )
    end
    if opener and opener > lnum and opener < f.last then
      if innermost or is_rest then
        continue_with(f, opener, hidden_brackets(f.line(opener), false, f.filetype), lnum)
        lnum, line = opener, f.line(opener)
      else
        closers, rest = nil, nil
      end
    end
  end
  return closers, rest, lnum, line
end

--- The closers, each where it stands on the last line. A bracket is
--- coloured like the opener it pairs with on the line before the dots:
--- dim when that opener is one the fold hides behind. What is no bracket
--- (a word that closes a block, a string's quotes, a directive, a fence)
--- reads as it does on its own line. Each is marked as the end of what
--- the fold hides, whatever its colour. A bracket keeps what is drawn
--- under it where it stands (a diagnostic's underline), and takes none
--- from the opener.
---@param f crease.line.Fold
---@param lnum integer the line before the dots
---@param line string and its text
---@param closers string
local function closers_in_colour(f, lnum, line, closers)
  local chunks = f.chunks
  local _, hl, _, plain = highlighted(f.buf, lnum, line)
  local over = decorated(f.buf, f.last, f.foot)
  local dim_from = select(2, trailing_openers(line, f.filetype))
  local openers = unmatched_openers(line, f.filetype)
  local indent = #f.foot:match("^%s*")
  --- Whether the closer at `k` is a bracket, or stands with one: a `>`,
  --- and the `,` or `;` after a bracket.
  local function bracket(k)
    local ch = closers:sub(k, k)
    return ch:match("[%)%]}>]") ~= nil or (ch:match("[,;]") ~= nil and k > 1 and bracket(k - 1))
  end
  local i = 1
  while i <= #closers do
    local ch = closers:sub(i, i)
    if bracket(i) then
      local groups = "CreaseEllipsis"
      if pairs_of[ch] then
        local col = table.remove(openers)
        if col and not (dim_from and col >= dim_from) then
          groups = (plain or hl)[col] or "CreaseText"
        end
      end
      local under = over and over[indent + i]
      if under then
        -- (a dim one is dim by its topmost group)
        groups = groups == "CreaseEllipsis" and (under .. " " .. groups) or (groups .. " " .. under)
      end
      local group = groups:match("%S+$")
      chunks[#chunks + 1] = { ch, group, f.last, indent + i - 1, ch, group ~= groups and groups or nil }
      i = i + 1
    else
      local j = i
      while j < #closers and not bracket(j + 1) do
        j = j + 1
      end
      -- (a quote closes the string that is open, and no bracket)
      for k = i, j do
        local top = openers[#openers]
        if top and line:sub(top, top) == pairs_of[closers:sub(k, k)] then
          openers[#openers] = nil
        end
      end
      for _, c in ipairs(between((highlighted(f.buf, f.last, f.foot)), indent + i, indent + j)) do
        c[7] = true
        chunks[#chunks + 1] = c
      end
      i = j + 1
    end
  end
end

--- What follows the closers on the last line, so a parameters-only fold
--- reads `fn send( ... ) -> Result<(), Error> {`.
---@param f crease.line.Fold
---@param closers string
---@param rest string?
local function after_closers(f, closers, rest)
  local chunks = f.chunks
  if rest and rest ~= "" then
    -- the remainder of the last line, highlighted in place; an opener it
    -- ends with (the `{` of `) -> R {`) starts something visible below the
    -- fold, so it keeps its colour. Chunks come with tabs expanded, so the
    -- indent is dropped by stripping blanks, not by counting its bytes.
    local skip, pos, started = #closers, 0, false -- the closers are already rendered
    for _, c in ipairs((highlighted(f.buf, f.last, f.foot, {}))) do
      if not started then
        c = slice(c, #c[1]:match("^%s*") + 1)
        started = c[1] ~= ""
      end
      if started then
        local text = c[1]
        if pos + #text > skip then
          chunks[#chunks + 1] = pos < skip and slice(c, skip - pos + 1) or c
        end
        pos = pos + #text
      end
    end
  end
end

--- The tail after the walk: ` ... `, then what closes the fold and what
--- follows it on the last line.
---@param f crease.line.Fold
---@param lnum integer the walk's last line
---@param line string and its text
local function tail(f, lnum, line)
  local closers, rest
  closers, rest, lnum, line = closing(f, lnum, line)
  local chunks = f.chunks

  -- a head fold ends on the line that opens the body (`{` alone under a
  -- wrapped condition): show it, so `if self`, `{` reads `if self ... {`.
  -- (The line leaves that bracket open. One that begins with a bracket
  -- and closes it is the end of the last statement inside: `{3, 4}};`.)
  if not closers and f.foot:match("^%s*[%({%[]") and #unmatched_openers(f.foot, f.filetype) > 0 and f.last > lnum then
    -- (with dots, for it is a fold; unless the line has dots already and
    -- this is the very next line: `f( ... )`, `{` reads `f( ... ) {`)
    local dotted = false
    for _, c in ipairs(chunks) do
      dotted = dotted or (not c[3] and c[1]:find("...", 1, true) ~= nil)
    end
    continue_with(f, f.last, {}, dotted and lnum or nil)
    return chunks
  end

  dots(chunks, closers and " ... " or " ...")
  if not closers then
    return chunks
  end
  if closers:match("^</") or closers:match("^/?>$") then
    -- a closing tag keeps its own colours (the one closer that isn't dim:
    -- `</main>` reads as the tag it is, not as punctuation)
    -- (and what follows it on the line is shown as after a bracket:
    -- `</div>;`, `</>}`, `>text</a>`)
    local indent = #f.foot:match("^%s*")
    for _, c in ipairs(between((highlighted(f.buf, f.last, f.foot)), indent + 1, indent + #closers)) do
      c[7] = true -- (the end of what the fold hides, as any closer is)
      chunks[#chunks + 1] = c
    end
    after_closers(f, closers, rest)
    return chunks
  end
  closers_in_colour(f, lnum, line, closers)
  after_closers(f, closers, rest)
  return chunks
end

--- The fold line for lines first_lnum..last_lnum of the buffer, as
--- chunks `{ text, group, lnum?, col?, raw? }`: text drawn from a buffer
--- line carries that line and the 0-based byte column it starts at (its
--- raw text too, tabs unexpanded); drawn text (` ... `, Go's
--- `{ return err }`) carries none. An import run and a block comment have
--- shapes of their own, and a language may have one (Go's error check);
--- everything else is the walk through the fold's segments and the tail.
---@return crease.line.Chunk[]
local function construct(buf, first_lnum, last_lnum)
  local filetype = vim.bo[buf].filetype
  --- A line of the fold as the fold line shows it. Every line but the
  --- last has something after it there, the dots or the line gone on
  --- with: a comment it ends in is hidden with what the fold hides, or
  --- what follows would read as part of the comment. The line then is
  --- its code, for the brackets it leaves open as well.
  local function line_at(lnum)
    local text = vim.api.nvim_buf_get_lines(buf, lnum - 1, lnum, false)[1] or ""
    return lnum < last_lnum and shape.before_comment(text, filetype) or text
  end
  local f = {
    buf = buf,
    first = first_lnum,
    last = last_lnum,
    head = line_at(first_lnum),
    foot = line_at(last_lnum),
    filetype = filetype,
    line = line_at,
    chunks = {},
  }
  local own = languages.line(f.filetype)
  return imports(f) or block_comment(f) or (own and own(f, highlighted)) or tail(f, walk(f))
end

--- The fold line built (construct), and with it the lines it was
--- coloured from, each with the extmarks read on it then. An error of
--- the building is raised as it was, and nothing is left noted.
---@return crease.line.Chunk[] chunks
---@return { [1]: integer, [2]: table[] }[] read
local function constructed(buf, first_lnum, last_lnum)
  reading = {}
  local ok, chunks = pcall(construct, buf, first_lnum, last_lnum)
  local read = reading
  reading = nil
  if not ok then
    error(chunks, 0)
  end
  return chunks, read
end

--- The sources that have a diagnostic in a buffer, each by its
--- namespace: asked for when they are wanted, until a diagnostic of the
--- buffer changes (M.diagnosed). A buffer none has one in asks nothing
--- of any mark. Where a source underlines is asked of it at every use:
--- it may come to underline with no word to anybody (its diagnostics
--- shown when Insert mode is left, a setting changed).
local sources = {} ---@type table<integer, integer[]>

--- The underlines of diagnostics, the worst kind first.
local kinds = {
  DiagnosticUnderlineError = 1,
  DiagnosticUnderlineWarn = 2,
  DiagnosticUnderlineInfo = 3,
  DiagnosticUnderlineHint = 4,
}

--- The underline of the worst diagnostic that is underlined in a stretch
--- of the buffer, from one place up to another (0-based; an end column
--- of -1 is the line's end): its group. A diagnostic that ends where the
--- stretch begins, or begins where it ends, is none of its own.
---@param stretch integer[] `{ row, col, end row, end col }`
---@return string?
local function underlined(buf, stretch)
  local row, col, end_row, end_col = stretch[1], stretch[2], stretch[3], stretch[4]
  local worst
  local mine = sources[buf]
  if not mine then
    local seen = {}
    mine = {}
    for _, diagnostic in ipairs(vim.diagnostic.get(buf)) do
      local source = diagnostic.namespace
      if source and not seen[source] then
        seen[source], mine[#mine + 1] = true, source
      end
    end
    sources[buf] = mine
  end
  for _, source in ipairs(mine) do
    local space = vim.diagnostic.get_namespace(source).user_data.underline_ns
    local marks = space
        and vim.api.nvim_buf_get_extmarks(buf, space, { row, col }, { end_row, end_col }, {
          details = true,
          overlap = true,
        })
      or {}
    for _, mark in ipairs(marks) do
      local details = mark[4]
      local kind = kinds[details.hl_group]
      if kind and details.end_row and not (worst and kinds[worst] <= kind) then
        local ends_after = details.end_row > row or (details.end_row == row and details.end_col > col)
        local begins_before = mark[2] < end_row or (mark[2] == end_row and (end_col == -1 or mark[3] < end_col))
        if ends_after and begins_before then
          worst = details.hl_group
        end
      end
    end
  end
  return worst
end

--- The pieces of a fold line that stand for what is hidden, each with
--- the stretch of the buffer it stands for: a piece that is only drawn
--- (the dots; what a language draws of its own, as Go's `{ return err }`)
--- hides what lies between the piece with a place before it and the one
--- after it, or the fold's first place and its last where there is none.
---@param chunks crease.line.Chunk[]
---@return { [1]: integer, [2]: integer[] }[] the piece's index and its stretch
local function hides(first, last, chunks)
  local out = {}
  for index, c in ipairs(chunks) do
    if not c[3] and c[1]:find("%S") then
      local row, col, end_row, end_col = first - 1, 0, last - 1, -1
      for before = index - 1, 1, -1 do
        local b = chunks[before]
        if b[3] then
          row, col = b[3] - 1, b[4] + #b[5]
          break
        end
      end
      for after = index + 1, #chunks do
        local a = chunks[after]
        if a[3] then
          end_row, end_col = a[3] - 1, a[4]
          break
        end
      end
      if end_row > row or (end_row == row and (end_col == -1 or end_col > col)) then
        out[#out + 1] = { index, { row, col, end_row, end_col } }
      end
    end
  end
  return out
end

--- The fold line with a diagnostic's underline on each piece that hides
--- one: the underline of the worst that is underlined there, under the
--- piece's own group (by its topmost group a piece is what it is), and
--- not under the blanks it begins or ends with. Returns the line, and
--- for each such piece its stretch and the underline found there, to see
--- later whether the line stands.
---@param chunks crease.line.Chunk[]
---@return crease.line.Chunk[] chunks
---@return { [1]: integer[], [2]: string? }[] hidden
local function with_diagnostics(buf, first, last, chunks)
  local hidden, under = {}, {}
  for _, h in ipairs(hides(first, last, chunks)) do
    local found = underlined(buf, h[2])
    hidden[#hidden + 1] = { h[2], found }
    under[h[1]] = found
  end
  if next(under) == nil then
    return chunks, hidden
  end
  local out = {}
  for index, c in ipairs(chunks) do
    local found = under[index]
    if found then
      local lead, text, trail = c[1]:match("^(%s*)(.-)(%s*)$")
      if lead ~= "" then
        out[#out + 1] = { lead, c[2] }
      end
      out[#out + 1] = { text, c[2], nil, nil, nil, found .. " " .. (c[6] or c[2]) }
      if trail ~= "" then
        out[#out + 1] = { trail, c[2] }
      end
    else
      out[#out + 1] = c
    end
  end
  return out, hidden
end

---@class crease.line.Kept the fold lines built for a buffer as it stands
---@field tick integer the buffer's changedtick
---@field levels table? the levels of the server's folds, the very table: an answer makes new folds and new levels with no change of text
---@field by string what colours the buffer (colours.by)
---@field filetype string its filetype: whose fold line it is, and whose parser
---@field tabstop integer how wide its tabs are drawn
---@field vartabstop string
---@field lines table<string, { chunks: crease.line.Chunk[], read: { [1]: integer, [2]: table[] }[], hidden: { [1]: integer[], [2]: string? }[] }> by "first:last"

local kept = {} ---@type table<integer, crease.line.Kept>

--- The fold line for lines first_lnum..last_lnum of the buffer (see
--- construct). It is built once and handed out again, the very table, as
--- long as nothing it was built from is another: the buffer's text, its
--- folds, what colours it, and the extmarks on the lines it was coloured
--- from, which come and go with no change of text (a server's semantic
--- tokens) and are read again each time, as is the underline of the worst
--- diagnostic in what each run of dots hides; and its filetype and the
--- width of its tabs, which may be set with no event. Nobody changes a line
--- handed out. Colours and options that change with no word to the
--- buffer have the lines forgotten (M.forget).
---@return crease.line.Chunk[]
function M.build(buf, first_lnum, last_lnum)
  buf = buf == 0 and vim.api.nvim_get_current_buf() or buf
  local st = states[buf]
  local tick, levels = vim.api.nvim_buf_get_changedtick(buf), st and st.levels
  local by, filetype = colours.by(buf), vim.bo[buf].filetype
  local tabstop, vartabstop = vim.bo[buf].tabstop, vim.bo[buf].vartabstop
  local k = kept[buf]
  local stood = k and k.tick == tick and k.levels == levels and k.by == by and k.filetype == filetype
  if not (stood and k.tabstop == tabstop and k.vartabstop == vartabstop) then
    k = { tick = tick, levels = levels, by = by, filetype = filetype, lines = {} }
    k.tabstop, k.vartabstop = tabstop, vartabstop
    kept[buf] = k
  end
  local key = first_lnum .. ":" .. last_lnum
  local line = k.lines[key]
  if line then
    local stands = true
    for _, read in ipairs(line.read) do
      if not colours.same_marks(read[2], colours.marks_on(buf, read[1])) then
        stands = false
        break
      end
    end
    if stands then
      for _, h in ipairs(line.hidden) do
        if underlined(buf, h[1]) ~= h[2] then
          stands = false
          break
        end
      end
    end
    if stands then
      return line.chunks
    end
  end
  local chunks, read = constructed(buf, first_lnum, last_lnum)
  -- (a line coloured twice for one fold line is read once to see it stands)
  local once, seen = {}, {}
  for _, r in ipairs(read) do
    if not seen[r[1]] then
      seen[r[1]] = true
      once[#once + 1] = r
    end
  end
  local hidden
  chunks, hidden = with_diagnostics(buf, first_lnum, last_lnum, chunks)
  k.lines[key] = { chunks = chunks, read = once, hidden = hidden }
  return chunks
end

--- Forget the fold lines kept for a buffer, or for every buffer: what
--- they were built from has changed in a way the buffer does not say (a
--- colourscheme, an option). The sources that have a diagnostic there
--- are asked again with them.
function M.forget(buf)
  if buf then
    kept[buf] = nil
  else
    kept = {}
  end
  M.diagnosed(buf and { buf = buf } or nil)
end

--- A diagnostic of a buffer has changed: which sources have one in it
--- is asked again.
---@param ev? { buf: integer } the event, as an autocommand has it
function M.diagnosed(ev)
  if ev and ev.buf then
    sources[ev.buf] = nil
  else
    sources = {}
  end
end

return M
