-- crease.ranges, rule by rule: the conditions the captured server answers
-- in ranges.lua never reach, each on the smallest input that turns on it.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/lib.lua")
local ranges = require("crease.ranges")
local function span(list)
  local out = {}
  for _, r in ipairs(list) do
    out[#out + 1] = (r.s + 1) .. ".." .. (r.e + 1)
  end
  return table.concat(out, " ")
end
--- The normalised shape of server ranges given as { first, last } rows.
local function shapes(rows, lines, filetype)
  local list = {}
  for _, r in ipairs(rows) do
    list[#list + 1] = { startLine = r[1], endLine = r[2], kind = r.kind }
  end
  return span(ranges.normalize(list, lines, filetype))
end
lib.run(function(t)
  local check = t.check
  -- brackets inside strings and comments don't count toward the balance:
  -- counted, the `)` would close the call and it would not grow onto its `)`
  for _, case in ipairs({
    { "a string", 'call(")",' },
    { "a raw string", "call(`)`," },
    { "a character", "call(')'," },
    { "a line comment", "call( // )" },
  }) do
    check("a bracket in " .. case[1] .. " isn't counted", shapes({ { 0, 1 } }, { case[2], "    1,", ")" }), "1..3")
  end
  -- a statement whose `{` wrapped onto a later line: the head is a fold of
  -- its own, through the line the body starts on
  check(
    "a wrapped head gets its own range",
    shapes({ { 0, 3 }, { 2, 3 } }, { "if self", "    .ready()", "{", "    go();", "}" }),
    "1..5 1..3 3..5"
  )
  check(
    "a head of one line is no fold",
    shapes({ { 0, 2 }, { 1, 2 } }, { "fn f()", "{", "    go();", "}" }),
    "1..4 2..4"
  )
  check(
    "a closing tag ends a head the way a bracket does",
    shapes({ { 0, 4 }, { 2, 4 } }, { "<a", '  href="x"', ">", "  text", "</a>" }),
    "1..5 1..3 3..5"
  )
  -- tags
  check(
    "a self-closing tag's `/>` joins a range that starts on the tag",
    shapes({ { 0, 1 } }, { "<Hero", '  title="Hi"', "/>" }),
    "1..3"
  )
  check(
    "a closing tag joins only the element it closes",
    shapes({ { 0, 2 } }, { "<div>", "  <span>a", "  </span>", "</section>" }),
    "1..3"
  )
  check(
    "lines under a tag that already closed aren't its attributes",
    shapes({ { 1, 2 } }, { "<div>", "  a={1}", "  b={2}", "/>" }),
    "2..3"
  )
  for _, tag in ipairs({ "Foo.Bar", "my-element", "a_b" }) do
    local lines = { "<" .. tag .. ">", "  a", "</" .. tag .. ">" }
    check("a tag named " .. tag .. " closes like any other", shapes({ { 0, 1 } }, lines), "1..3")
  end
  check(
    "a range that starts on a tag isn't moved up to the tag above",
    shapes({ { 1, 2 } }, { "<a", "<b", "  x", "/>" }),
    "2..4"
  )
  check(
    "a line starting with `>` under plain code ends no tag",
    shapes({ { 1, 2 } }, { "foo(", "  a,", "  b", "> c" }),
    "2..3"
  )
  -- block comments: only a comment range that starts on the `/*` grows
  local comment = { "/*", " * one", " * two", " */" }
  check("a comment range inside a block comment is left alone", shapes({ { 1, 2, kind = "comment" } }, comment), "2..3")
  check("a range that isn't a comment doesn't grow onto ` */`", shapes({ { 0, 2 } }, comment), "1..3")
  -- keyword blocks
  check(
    "a closed repeat/until doesn't swallow its parent's `end`",
    shapes({ { 0, 2 } }, { "repeat", "  x = x + 1", "until x > 3", "end" }, "lua"),
    "1..3"
  )
  local sh = {
    "if a; then",
    "  echo a",
    "elif b; then",
    "  echo b",
    "else",
    "  echo c",
    "fi",
    "",
    "for f in *; do",
    "  echo $f",
    "done",
    "case $x in",
    "  (a) echo a ;;",
    "esac",
  }
  for _, filetype in ipairs({ "sh", "bash", "zsh" }) do
    check(
      filetype .. ": branches, loops and cases close on their keywords",
      shapes({ { 0, 1 }, { 2, 3 }, { 4, 5 }, { 8, 9 }, { 11, 12 } }, sh, filetype),
      "1..7 1..3 3..7 3..5 5..7 9..11 12..14"
    )
  end
  local function words(fn, cases)
    local out = {}
    for _, c in ipairs(cases) do
      out[#out + 1] = tostring(fn(c[1], c[2]))
    end
    return table.concat(out, " ")
  end
  check(
    "the closing keyword a line starts with",
    words(ranges.closing_keyword, {
      { "  end", "lua" },
      { "elseif x then", "lua" },
      { "until done", "lua" },
      { "fi", "sh" },
      { "done", "bash" },
      { "esac", "zsh" },
      { "ending = 1", "lua" }, -- a longer word
      { "x = 1 end", "lua" }, -- not at the start
      { "end", "go" }, -- no keyword blocks in the filetype
    }),
    "end elseif until fi done esac nil nil nil"
  )
  check(
    "a line that opens a keyword block it doesn't close",
    words(ranges.opens_block, {
      { "if x then", "lua" },
      { "else", "lua" },
      { "local f = function()", "lua" },
      { "for f in *; do", "sh" },
      { "while read l; do", "zsh" },
      { "local t = {", "lua" }, -- an open bracket counts too
      { "if x then return end", "lua" }, -- closed on the line
      { "x = 1", "lua" },
      { "done", "bash" },
      { "if x then", "go" },
    }),
    "true true true true true true false false false false"
  )
  -- resolve
  local function resolved(list, owners)
    return span(ranges.resolve(list, owners))
  end
  check(
    "an owner named for a row where no range starts changes nothing",
    resolved({ { s = 0, e = 3 } }, { [3] = "start" }),
    "1..4"
  )
  check(
    "a range left with one row is no fold",
    resolved({ { s = 0, e = 1 }, { s = 1, e = 3 } }, { [1] = "start" }),
    "2..4"
  )
  check(
    "two ranges left with the same rows make one fold",
    resolved({ { s = 0, e = 5 }, { s = 0, e = 2 }, { s = 2, e = 5 }, { s = 3, e = 5 } }, {}),
    "1..6 1..3 4..6"
  )
  check("resolve keeps a range's kind", ranges.resolve({ { s = 0, e = 2, kind = "imports" } }, {})[1].kind, "imports")
  -- levels: neighbours at one depth need the first one's end marked, or Vim
  -- sees a single fold
  local lv = ranges.levels({ { s = 0, e = 1 }, { s = 2, e = 3 } })
  local out = {}
  for row = 0, 3 do
    out[#out + 1] = (lv[row][2] or "") .. lv[row][1]
  end
  check("a fold's end is marked when the next row is as deep", table.concat(out, " "), ">1 <1 >1 1")
end)
