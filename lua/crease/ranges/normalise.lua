-- The pure half of the folds: a server's ranges in, the folds Vim is to
-- hold and their levels out. No buffer, no window, no server here.
--
-- Server ranges are normalised (M.normalise) in stages:
--  1. grow: servers follow VS Code's convention and stop a range one line
--     short so the closing bracket stays visible (`}`, `});`, `}, log)`,
--     `</div>`); the closer joins the fold. Keyword blocks close the same
--     way (Lua's `end`, a shell's `fi`). An opening tag's attribute list
--     grows into the tag itself (`<Hero` ... `/>`). A range that runs
--     through its closer already (a syntax tree's node) is left as it is.
--     A conditional of the preprocessor's closes as a keyword block does
--     (`#if` ... `#elif` ... `#endif`), where a server folds them. Then,
--     of two ranges that cross, the lesser goes: a region the syntax
--     tree added, or a conditional (one around nothing but a block's last
--     brace, say), across a block of the server's.
--  2. heads and bodies: a statement whose body starts lines later gets a
--     range for its wrapped head (`if self` ... `{`); a range whose head is
--     its own range gets one for the body (`>` ... `</a>`, `) -> R {` ... `}`).
--     Two ranges that end on one line are not always head and body: the
--     inner one may be a chain's last link, or the last thing inside.
--  3. chains: neighbours that share a line (if / else if / else,
--     parameters / body) also get one range covering all of them.
--
-- Neighbours then share lines (`) -> R {`, `} else {`, `>`), and Vim gives
-- a line to one fold. M.resolve hands each shared line to one of the two,
-- as an owners table says, and M.levels turns what is left into the levels
-- the fold expression returns. The owner is decided when a fold is made
-- (crease.fold.make): fold the if branch and it reads `if x { ... } else {`; fold the
-- else branch instead and it reads `} else { ... }` with the if body open.
-- When the neighbour is already closed, the fold grows to the chain:
-- `if x { ... } else { ... }`, `fn f( ... ) -> R { ... }`.
--
-- What is asked of one line's text is in crease.ranges.text, and
-- M.resolve, M.shallow and M.levels are in crease.ranges.levels.
local languages = require("crease.languages")
local levels = require("crease.ranges.levels")
local the_text = require("crease.ranges.text")
local stripped, leading_closer = the_text.stripped, the_text.leading_closer
local closed_element, closing_tag = the_text.closed_element, the_text.closing_tag
local opening_tag, tag_end, ends_tag = the_text.opening_tag, the_text.tag_end, the_text.ends_tag
local open_conditionals = the_text.open_conditionals

local M = {}

-- What the other parts of this are known by from outside; and the
-- stages below ask this table for the two of the directives.
M.closing_keyword, M.ends_head, M.keyword_blocks = the_text.closing_keyword, the_text.ends_head, the_text.keyword_blocks
M.closing_directive, M.opens_conditional = the_text.closing_directive, the_text.opens_conditional
M.resolve, M.shallow, M.levels = levels.resolve, levels.shallow, levels.levels

---@class crease.Range 0-based rows, closer included
---@field s integer
---@field e integer
---@field kind? string
---@field whole true? it ran through its closer as it was given (a syntax tree's node): not grown
---@field fresh true? Vim has not been shown this range's fold yet
---@field head string? its first line's text when the server named it: what it is known by if the file is read again
---@field tail string? its last line's text then: the range stands while both lines read as they did
---@field joined true? a fold made of a run of a chain's branches (crease.fold.make): no range a server gave

--- What the lines of the answer being normalised have been found to hold.
--- A line lies in every range around it, and each range asks the same
--- things of it: they are worked out once for an answer. All of them
--- follow from the line's text and the language alone.
---@class crease.Once
---@field lines string[] the answer's lines: what is kept by row is theirs
---@field syn crease.Syntax and by this syntax
---@field kw table? and these keywords
---@field code table<string, string> a line's text -> its code
---@field left table<string, integer> a line's code -> what it leaves open
---@field net table<integer, integer> a row -> its openers less its closers
---@field tags table<string, table<integer, integer>> an element's name -> a row -> how many it opens less how many it closes
local once ---@type crease.Once?

--- A line's code (stripped), once for an answer.
---@param text string
---@param syn crease.Syntax
local function code(text, syn)
  if not (once and once.syn == syn) then
    return stripped(text, syn)
  end
  local known = once.code[text]
  if not known then
    known = stripped(text, syn)
    once.code[text] = known
  end
  return known
end

--- The same, of a line in a file of the filetype: for the fold line, which
--- asks of a line's code what it leaves open.
---@param text string
---@param filetype? string
function M.code(text, filetype)
  return code(text, languages.syntax(filetype))
end

--- How many more elements of the name the lines open than they close
--- ("" for fragments): above 0, one of them is still open after the last
--- line. A tag that closes itself on its own line opens nothing, and what
--- stands in braces that close on the same line is an expression: it
--- opens and closes nothing beyond itself, and a `<` or `>` in it is no
--- tag's (`onClick={() => go()}`, `{a < b}`). (Counted off the text: a
--- tag that closes itself lines later counts as open, which errs towards
--- open.)
local function open_elements(lines, first, last, name)
  local opener = name == "" and "<>" or ("<" .. vim.pesc(name) .. "%f[^%w%.%-_]")
  local closer = "</" .. name .. ">"
  local rows = once and once.lines == lines and once.tags or nil
  if rows then
    rows[name] = rows[name] or {}
    rows = rows[name]
  end
  local open = 0
  for row = first, last do
    local by = rows and rows[row]
    if not by then
      by = 0
      local text = (lines[row + 1] or ""):gsub("%b{}", "")
      local from = 1
      while true do
        local s, e = text:find(opener, from, name == "")
        if not s then
          break
        end
        if not text:sub(e + 1):match("^[^<>]*/>") then
          by = by + 1
        end
        from = e + 1
      end
      from = 1
      while true do
        local _, e = text:find(closer, from, true)
        if not e then
          break
        end
        by = by - 1
        from = e + 1
      end
      if rows then
        rows[row] = by
      end
    end
    open = open + by
  end
  return open
end

--- Whether a line begins by closing or opening something: a bracket, a
--- tag's end, a closing keyword. The body of a statement whose head wraps
--- starts on such a line (`) -> R {`, `{`, `>`, `elseif x then`), and a
--- fold line goes on with one. A line that begins with a word begins a
--- statement or an item of its own. (Not a directive of the
--- preprocessor's: a conditional has branches, and no head and body.)
local function continues(text, kw)
  return text:match("^%s*[%({%[]") ~= nil or tag_end(text) or leading_closer(text, kw) ~= nil
end

--- Whether a body may begin on the line: it begins by closing or opening
--- something, or ends by opening it (a bracket, or the `>` that ends an
--- opening tag: not the `>` of `=>` or `->`).
local function opens_body(text, kw)
  return continues(text, kw) or text:match("[%({%[]%s*$") ~= nil or text:match("[^=%-]>%s*$") ~= nil
end

--- The same, of a line in a file of the filetype.
function M.continues(text, filetype)
  return continues(text, languages.keywords(filetype))
end

--- What a range's first line leaves open: the brackets and the keyword
--- blocks it opens and does not close. A closer with nothing before it on
--- the line to close is another range's, wherever on the line it stands
--- (`} else {`, `}).catch(() => {`, the `)` that ends the parameters in
--- `cb func(int) int) error {`), and so is a closing word (`end,
--- function()`): the count never falls below nothing.
---@param text string the line's code
local function left_open(text, kw)
  local known = once and once.kw == kw and once.left or nil
  if known and known[text] then
    return known[text]
  end
  local marks = {} -- { column, 1 for what opens or -1 for what closes }
  for at, ch in text:gmatch("()([%(%[{%)%]}])") do
    marks[#marks + 1] = { at, (ch == "(" or ch == "[" or ch == "{") and 1 or -1 }
  end
  if kw then
    for at, word in text:gmatch("()%f[%w_]([%a_][%w_]*)") do
      local by = (kw.open[word] and 1) or (kw.close[word] and -1)
      if by then
        marks[#marks + 1] = { at, by }
      end
    end
    table.sort(marks, function(a, b)
      return a[1] < b[1]
    end)
  end
  local open = 0
  for _, mark in ipairs(marks) do
    open = math.max(open + mark[2], 0)
  end
  if known then
    known[text] = open
  end
  return open
end

--- Openers minus closers over the range's lines (0-based rows), the first
--- line counted for what it leaves open: positive means the range hasn't
--- closed yet.
local function balance(lines, first, last, kw, syn)
  local rows = once and once.lines == lines and once.syn == syn and once.kw == kw and once.net or nil
  local net = left_open(code(lines[first + 1] or "", syn), kw)
  for row = first + 1, last do
    local by = rows and rows[row]
    if not by then
      by = 0
      local text = code(lines[row + 1] or "", syn)
      for ch in text:gmatch("[%(%[{%)%]}]") do
        by = by + ((ch == "(" or ch == "[" or ch == "{") and 1 or -1)
      end
      if kw then
        -- (whole names: `range_end` and `end1` hold no `end`)
        for word in text:gmatch("%f[%w_][%a_][%w_]*") do
          if kw.open[word] then
            by = by + 1
          elseif kw.close[word] then
            by = by - 1
          end
        end
      end
      if rows then
        rows[row] = by
      end
    end
    net = net + by
  end
  return net
end

--- Whether the line opens a keyword block it doesn't close (`if x then`,
--- `function f()`, `else`), in the filetype's blocks.
function M.opens_block(text, filetype)
  local kw = languages.keywords(filetype)
  return kw ~= nil and balance({ text }, 0, 0, kw, languages.syntax(filetype)) > 0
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
local function grow(list, lines, kw, syn)
  local lists = {} -- the attribute lists made into their tags, by the rows they were given with
  local given = {} -- how many ranges were given with the same rows
  for _, r in ipairs(list) do
    given[levels.key(r.s, r.e)] = (given[levels.key(r.s, r.e)] or 0) + 1
  end
  for _, r in ipairs(list) do
    local n = r.e + 1
    -- nil past the last line: nothing to grow onto. And nothing for a
    -- range that has its closer already
    local text = not r.whole and lines[n + 1] or nil
    local head = lines[r.s + 1] or ""
    local grows = false
    if text and leading_closer(text, kw) and balance(lines, r.s, r.e, kw, syn) > 0 then
      grows = true -- `}`, `});`, `}, log)`, `).bar()`: the closer joins the fold
    elseif text and r.kind == "comment" and text:match("^%s*%*/") and head:match("^%s*/%*") then
      grows = true -- clangd stops a block comment short of its ` */`
    elseif
      text
      and r.kind == "comment"
      and syn.long
      and text:match("^%s*%-*%]=*%]")
      and head:match("^%s*%-%-%[=*%[")
    then
      grows = true -- and a server Lua's comment in long brackets short of its `]]` or `--]]`
    elseif text and closed_element(text) then
      -- `</div>`, or a fragment's `</>`: after a range in which an element
      -- of that name is still open (one opened anywhere on its lines:
      -- `return <div>`; and not one closed in it already, as its own
      -- children of the same name are)
      grows = open_elements(lines, r.s, r.e, closed_element(text)) > 0
    elseif text and closing_tag(text) then
      -- `/>`: after a tag that closes itself, opened on the first line
      grows = opening_tag(head) ~= nil
    elseif text and M.closing_directive(text) and M.opens_conditional(head) and r.kind ~= "comment" then
      -- `#endif`, `#elif`, `#else`: after a conditional, or a branch of
      -- one, that is still open (a server that folds them stops a line
      -- short of the directive, as it does of a bracket)
      grows = open_conditionals(lines, r.s, r.e) > 0
    end
    if text and ends_tag(text) and not opening_tag(head) and r.s > 0 then
      -- `<Hero` / attrs / `/>`: the server folds the attributes alone; fold
      -- the tag instead, from `<Hero` through its `/>` or `>`. Where the
      -- `>` stands behind the last attribute's closers (`}}>`), what ends
      -- above that line may be the list or what its last attribute holds,
      -- a callback say, which keeps its fold. The list closes what its
      -- first line opens, on that line or on one inside it. A range that
      -- never does is what the bracket holds, unless the server gave
      -- those rows twice: then the first is the list
      local above, rows = lines[r.s] or "", levels.key(r.s, r.e)
      local attributes = tag_end(text) or (given[rows] > 1 and not lists[rows])
      for row = r.s, attributes and -1 or r.e do
        attributes = attributes or balance(lines, r.s, row, kw, syn) == 0
      end
      if opening_tag(above) and not above:find(">", 1, true) and attributes then
        lists[rows] = true
        r.s = r.s - 1
        grows = true
      end
    end
    if grows then
      r.e = n
    end
  end
end

--- Of two ranges that cross, the lesser goes, for Vim holds no two folds
--- that cross: a conditional of the preprocessor's across a block of the
--- server's, whoever gave the conditional, and a region the syntax tree
--- added across any range of the server's. The server's blocks are the
--- language's own; a conditional does not nest with braces (`#if` /
--- `} // extern "C"` / `#endif`; `#if` / `} catch (...) {` / `}` /
--- `#endif`), and a tree may pair a `#if` with an `#endif` far below.
--- Two that share one line are neighbours, and both stay.
local function uncrossed(list, lines)
  local conditionals = {} -- the server's ranges that are conditionals of the preprocessor's
  for _, r in ipairs(list) do
    conditionals[r] = not r.whole and M.opens_conditional(lines[r.s + 1] or "")
  end
  local function conditional(r)
    return conditionals[r]
  end
  local function block(r)
    return not r.whole and not conditionals[r]
  end
  --- The ranges without those of `lesser` that one of `greater` crosses:
  --- one that begins above it ends inside it, or one that begins inside
  --- it ends below.
  local function without(ranges, lesser, greater)
    local from, to = {}, {} -- by row: the first row of the greater ranges that end there, the last of those that begin there
    for _, r in ipairs(ranges) do
      if greater(r) then
        from[r.e] = math.min(from[r.e] or r.s, r.s)
        to[r.s] = math.max(to[r.s] or r.e, r.e)
      end
    end
    local out = {}
    for _, r in ipairs(ranges) do
      local crosses = false
      if lesser(r) then
        for row = r.s + 1, r.e - 1 do
          if (from[row] or r.s) < r.s or (to[row] or r.e) > r.e then
            crosses = true
            break
          end
        end
      end
      if not crosses then
        out[#out + 1] = r
      end
    end
    return out
  end
  list = without(list, function(r)
    return not block(r)
  end, block)
  return without(list, function(r)
    return r.whole
  end, conditional)
end

--- Stage 3: one range per chain of neighbours sharing a line.
local function chains(list)
  local starts, ends = index_by(list, "s"), index_by(list, "e")
  --- Whether another range holds this one and ends on the same line: what
  --- starts on that line is then that one's neighbour, not this one's (a
  --- callback inside an opening tag that ends `}}>` is no neighbour of the
  --- element's content).
  local function inner(r)
    for _, o in ipairs(ends[r.e]) do
      if o.s < r.s then
        return true
      end
    end
    return false
  end
  local function chain_end(r, seen)
    local e = r.e
    if inner(r) then
      return e
    end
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

--- Whether `b`, which ends where `r` does, is reached through a link:
--- another range that starts inside `r` ends on the line `b` starts on.
--- `b` is then the last link of a chain (an else after an else if), and
--- `r`'s lines down to it are the chain's first links: a fold of those
--- would cross the chain of the last ones, and Vim holds no folds that
--- cross. (A range that starts on `r`'s own first line and ends there is
--- the head itself: the parameters, before a body.)
local function linked(ends, r, b)
  for _, x in ipairs(ends[b.s] or {}) do
    if x.s > r.s then
      return true
    end
  end
  return false
end

--- Whether a range lies between `r` and `b`, which ends where `r` does:
--- one that begins inside `r` above `b` and ends there too (a `let` under
--- a lambda, above the set the `let` ends in). A head of `r` down to `b`
--- would begin outside that range and end inside it, and cross it; the
--- head is that range's to have.
local function between(ends, r, b)
  for _, x in ipairs(ends[r.e]) do
    if x.s > r.s and x.s < b.s then
      return true
    end
  end
  return false
end

--- Whether a line is nothing but closing brackets (`}`, `};`, `])`,
--- `},`). A range that ends on such a line and begins where a larger one
--- does is that one's first part (the first binding of several), not its
--- head: a head's last line goes on to say something (`) -> R {`, `>`,
--- `}}>`, `) -> R` before a `where`), and the body begins there.
local function only_closers(text)
  return text:match("^%s*[%)%]}]+[,;]?%s*$") ~= nil
end

--- Whether `r` still has a bracket of its own open where `b` begins: on
--- the lines above, and on `b`'s first line before the brackets that line
--- ends by opening, which are `b`'s. `b` is then inside that bracket: an
--- item in a list of them, and no body, whatever its first line begins
--- with (`call(`, `1,`, `[]int{`).
local function holds(lines, r, b, kw, syn)
  local open = balance(lines, r.s, b.s - 1, kw, syn)
  local text = code(lines[b.s + 1] or "", syn):gsub("[%({%[]+%s*$", "")
  for ch in text:gmatch("[%(%[{%)%]}]") do
    open = open + ((ch == "(" or ch == "[" or ch == "{") and 1 or -1)
  end
  return open > 0
end

--- Stage 2: the wrapped head of a statement whose body ends with it
--- (`if self` ... `{`), and the body of a range whose head is its own range
--- from the same line (`>` ... `</a>`), each through the line they share.
local function heads_and_bodies(list, lines, kw, syn)
  local out = {}
  local ends, starts = index_by(list, "e"), index_by(list, "s")
  for _, r in ipairs(list) do
    -- a head exists only where the shared last line is a closer's (a
    -- YAML block ending on its child's last line shares nothing)
    local last = lines[r.e + 1] or ""
    local heads = {} -- the last rows of the heads made for `r`
    if leading_closer(last, kw) or closing_tag(last) then
      for _, b in ipairs(ends[r.e]) do
        -- and only before a body. A range that ends where `r` does and
        -- begins with a word is the last thing in it (a clause's last
        -- statement, a call's last argument), not its body.
        local body = continues(lines[b.s + 1] or "", kw)
          and not linked(ends, r, b)
          and not between(ends, r, b)
          and not holds(lines, r, b, kw, syn)
        if b ~= r and b.s >= r.s + 2 and body then
          out[#out + 1] = { s = r.s, e = b.s }
          heads[#heads + 1] = b.s
        end
      end
    end
    -- The head, of the ranges that begin where `r` does, is the one that
    -- holds the others (an opening tag, with a value that wraps inside
    -- it), and it ends where a body begins: on a line that begins by
    -- closing or opening something, or ends by opening it. A range that
    -- only stops a line short of a closer in mid-line is no head, nor is
    -- one whose last line is nothing but its closer.
    local head
    for _, t in ipairs(starts[r.s]) do
      if t ~= r and t.e < r.e and t.e > t.s and (not head or t.e > head.e) then
        head = t
      end
    end
    -- Nor is a body made here where a head of `r` was made above that
    -- runs further down (to a block after a `where` clause, a range of
    -- its own): a body from here would begin inside that head and cross
    -- it.
    local below = false
    for _, row in ipairs(heads) do
      below = below or (head ~= nil and row > head.e)
    end
    local first_part = head and only_closers(lines[head.e + 1] or "")
    if head and opens_body(lines[head.e + 1] or "", kw) and not first_part and not below then
      out[#out + 1] = { s = head.e, e = r.e }
    end
  end
  return out
end

--- Server folding ranges, normalised (see the stages above): each runs
--- through its closer, chains and wrapped heads/bodies have ranges of
--- their own, neighbours may share a line. Sorted, no duplicates.
---@param ranges lsp.FoldingRange[] a server's, and what a syntax tree adds: those marked `whole = true`, which run through their closers already
---@param lines string[] the buffer's lines
---@param filetype? string for the keyword-delimited languages
---@return crease.Range[]
function M.normalise(ranges, lines, filetype)
  local kw, syn = languages.keywords(filetype), languages.syntax(filetype)
  local list = {}
  for _, r in ipairs(ranges) do
    if r.endLine > r.startLine then
      list[#list + 1] = { s = r.startLine, e = r.endLine, kind = r.kind, whole = r.whole }
    end
  end
  once = { lines = lines, syn = syn, kw = kw, code = {}, left = {}, net = {}, tags = {} }
  grow(list, lines, kw, syn)
  list = uncrossed(list, lines) -- (after growth: a block takes its closer's line first)
  -- heads and bodies before chains: derived from a chain, a "head" would
  -- be its first links (`if ... } else if ... {`), which overlaps the chain
  -- of its last links, and Vim can't hold overlapping folds
  vim.list_extend(list, heads_and_bodies(list, lines, kw, syn))
  vim.list_extend(list, chains(list))
  once = nil
  local out, seen = {}, {}
  for _, r in ipairs(list) do
    local key = levels.key(r.s, r.e)
    if not seen[key] then
      seen[key] = true
      out[#out + 1] = { s = r.s, e = r.e, kind = r.kind }
    end
  end
  table.sort(out, levels.by_start)
  return out
end

return M
