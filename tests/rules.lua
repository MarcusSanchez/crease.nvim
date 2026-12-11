-- crease.ranges, rule by rule: the conditions the server answers captured
-- in tests/ranges.lua never reach, each on the smallest input that turns on it.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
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
    list[#list + 1] = { startLine = r[1], endLine = r[2], kind = r.kind, whole = r.whole }
  end
  return span(ranges.normalise(list, lines, filetype))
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
  -- a line that lies in two ranges is asked for twice within one answer,
  -- as the later line of one and the first of the other: it is read as
  -- code both times. The bracket in its string counted the second time,
  -- the inner call would grow onto the outer one's `)`.
  check(
    "a line in two ranges is read as code for each: the bracket in its string counts for neither",
    shapes({ { 0, 2 }, { 1, 2 } }, { "f(", '  g("(",', "    1)", ")", "last" }),
    "1..4 2..3"
  )
  -- what is a string and what a comment is a language's own. One range
  -- from the first line to the line before the last, as a server stops
  -- short of the closer: it grows onto the last line unless something that
  -- is no code was counted
  local function grown(lines, filetype)
    return shapes({ { 0, #lines - 2 } }, lines, filetype) == "1.." .. #lines
  end
  local counted = {}
  for _, case in ipairs({
    { "lua: `end` in a comment", "lua", { "function f()", "  -- at the end", "  return 1", "end" } },
    { "lua: a bracket in a comment", "lua", { "function f()", "  -- see g)", "  return 1", "end" } },
    { "lua: a bracket in a string in single quotes", "lua", { "function f()", "  print('a) b')", "end" } },
    { "lua: `end` in a string in single quotes", "lua", { "function f(range)", "  return range['end']", "end" } },
    { "lua: a comment in long brackets on one line", "lua", { "function f()", "  --[[ see g) ]]", "end" } },
    {
      "lua: a comment in long brackets that ends lines below (its brackets pair there)",
      "lua",
      { "function f()", "  --[[ a note", "  that goes on ]]", "  return 1", "end" },
    },
    { "sh: `done` in a comment", "sh", { "for f in *; do", "  echo $f # done", "done" } },
    { "sh: a bracket in a comment", "sh", { "f() {", "  echo hi # :)", "}" } },
    { "sh: a bracket in a string in single quotes", "sh", { "f() {", "  echo 'a } b'", "}" } },
    { "sh: `$#` begins no comment", "sh", { "f() {", "  n=$# ; g() {", "    :", "  }", "}" } },
    { "python: a bracket in a comment", "python", { "x = [", "  1,  # ]", "]" } },
    { "python: a bracket in a string in single quotes", "python", { "x = [", "  'a ] b',", "]" } },
    { "python: `//` divides, and begins no comment", "python", { "x = [", "  7 // (2", "  ),", "]" } },
    { "toml: a bracket in a comment", "toml", { "a = [", "  1, # ]", "]" } },
    { "nix: a bracket in a comment", "nix", { "x = [", "  1 # ]", "];" } },
    { "yaml: a bracket in a comment", "yaml", { "a: [", "  1, # ]", "]" } },
    { "typescript: a bracket in a string in single quotes", "typescript", { "call(", "  'a ) b',", ")" } },
    { "go: an escaped quote before a bracket", "go", { "func f() {", '  s := "a \\" )"', "}" } },
    { "go: a raw string that ends in a backslash", "go", { "f(", "  `\\`, `)`,", ")" } },
    { "rust: a lifetime's quote opens no string", "rust", { "fn f<'a>(x: &'a str) -> Vec<(", "    i32,", ")> {" } },
    { "c: a character that is a quote, escaped", "c", { "f(", "  '\\'', ')',", ")" } },
    { "c: a character that is a double quote, escaped", "c", { "f(", '  \'\\"\', ")",', ")" } },
    {
      "sh: a backslash that ends a string in single quotes escapes nothing",
      "sh",
      { "f() {", "  echo 'a\\' ')'", "}" },
    },
  }) do
    if not grown(case[3], case[2]) then
      counted[#counted + 1] = case[1]
    end
  end
  check("what is no code in a language is not counted: its strings and its comments", counted, {})
  check(
    "an escaped quote hides no opener: the call is closed, and does not take the outer bracket",
    shapes({ { 0, 3 }, { 1, 2 } }, { "foo(", '  bar("\\"(",', "  1),", ")" }),
    "1..4 2..3"
  )
  check(
    "lua: a comment in long brackets that closes on its line opens nothing: a closed range does not grow",
    shapes({ { 0, 1 } }, { "x = {} --[[ a ]]", "y = 1", "}" }, "lua"),
    "1..2"
  )
  check(
    "lua: `--` in a string in long brackets begins no comment: the brackets pair on their line",
    shapes({ { 0, 1 } }, { "x = f([[git log --oneline]])", "y = 1", "}" }, "lua"),
    "1..2"
  )
  local opens_block = require("crease.ranges.normalise").opens_block
  check("whether a line opens a block is asked of its code: not of a comment, not of a string", {
    opens_block("x = 1 -- then", "lua"),
    opens_block("print('do')", "lua"),
    opens_block("if a then -- end", "lua"),
    opens_block("echo hi # do", "sh"),
  }, { false, false, true, false })
  -- a tag whose `>` ends its last attribute's line, behind that
  -- attribute's closers: the attribute list the server gives is the tag,
  -- and the element's content folds from that line (vtsls's rows)
  local ended = { "<button", '  className="b"', "  onClick={() => {", "    go();", "  }}>", "  text", "</button>" }
  check(
    "a tag whose `>` ends its last attribute's line: its attributes are the tag, and its content a fold",
    shapes({ { 0, 5 }, { 1, 3 }, { 2, 3 } }, ended),
    "1..7 1..5 3..5 5..7"
  )
  -- (where that attribute is the tag's first, the server gives the same
  -- rows twice: the list, and what the list holds)
  local first = { "<button", "  onClick={() => {", "    go();", "  }}>", "  text", "</button>" }
  check(
    "the same where that attribute is the first: the list is the tag, and the callback keeps its fold",
    shapes({ { 0, 4 }, { 1, 2 }, { 1, 2 } }, first),
    "1..6 1..4 2..4 4..6"
  )
  -- (a list whose first attribute opens a bracket closes it again inside
  -- the list: it is the list still, and what the attribute holds has its
  -- own range, of other rows)
  check(
    "a list that begins with a callback and goes on with more attributes is the list",
    shapes({ { 0, 8 }, { 1, 6 }, { 1, 2 }, { 5, 6 } }, {
      "<button",
      "  onClick={() => {",
      "    go();",
      "  }}",
      '  className="b"',
      "  style={{",
      "    a: 1,",
      "  }}>",
      "  text",
      "</button>",
    }),
    "1..10 1..8 2..4 6..8 8..10"
  )
  check(
    "closers and a `>` that the line goes on after end no tag: a type's braces are a type's",
    shapes({ { 1, 2 }, { 1, 3 } }, { "<Foo", "  render={(): Promise<{", "    a: number;", "  }> => x}", "/>" }),
    "1..5 2..4"
  )
  -- what a range's first line leaves open is what it opens and does not
  -- close: a closer there with nothing before it on the line to close is
  -- another range's, wherever on the line it stands
  check(
    "a closer after the first opener on a first line that closes nothing opened on it is another range's",
    shapes({ { 1, 2 } }, { "func f(a int,", "\tcb func(int) int) error {", "\treturn nil", "}" }),
    "2..4"
  )
  check(
    "and so is a closing word: the second of two functions that are a call's arguments",
    shapes({ { 0, 1 }, { 2, 3 } }, { "foo(function()", "  a()", "end, function()", "  b()", "end)" }, "lua"),
    "1..5 1..3 3..5"
  )
  check("a first line counts for what it leaves open, and a range that is closed does not grow for it", {
    shapes({ { 0, 2 } }, { "g(a)) + h({", "  1,", "})", "}" }),
    shapes({ { 0, 1 } }, { "} else {", "  x", "}" }),
    shapes({ { 0, 1 } }, { "}).catch(() => {", "  x", "})" }),
    opens_block("end, function()", "lua"),
    opens_block("end)", "lua"),
    -- (a word that closes what the line opened closes it; and a bracket
    -- after a closing word is counted after it, as it stands)
    shapes({ { 0, 1 } }, { "x = function() end", "y = 1", "end" }, "lua"),
    shapes({ { 0, 1 } }, { "end, {", "  1,", "})" }, "lua"),
  }, { "1..3", "1..3", "1..3", true, false, "1..2", "1..3" })
  -- a function as rustfmt wraps it, with its parameters, a `where` clause
  -- and its block each a range: the head runs down to the block, and no
  -- body is made after the parameters to cross it
  check(
    "wrapped parameters, a where clause and a block of its own: a head down to the block, and no folds that cross",
    shapes({ { 0, 8 }, { 0, 2 }, { 6, 8 } }, {
      "pub fn add<T>(",
      "    &mut self,",
      "    word: T,",
      ") -> Result<usize, Error>",
      "where",
      "    T: AsRef<str>,",
      "{",
      "    Ok(1)",
      "}",
    }, "rust"),
    "1..9 1..7 1..4 7..9"
  )
  -- Lua's comments in long brackets, over lines
  check("lua: a comment in long brackets grows onto the line that closes it, and leaves nothing open around it", {
    shapes(
      { { 0, 4 }, { 1, 2, kind = "comment" } },
      { "local function f()", "  --[[", "  old()", "  --]]", "  return 1", "end" },
      "lua"
    ),
    shapes({ { 0, 2 } }, { "t = {} --[[", "note", "--]]", "}" }, "lua"),
    shapes({ { 0, 1 } }, { "--[[ note ]] t = {", "  1,", "}" }, "lua"),
    -- (a comment of a level closes on brackets of that level: two plain
    -- ones inside it close nothing, and what follows them is comment)
    shapes({ { 0, 1 } }, { "x = {} --[==[ a ]] ((( ]==]", "y = 1", "}" }, "lua"),
  }, { "1..6 2..4", "1..3", "1..3", "1..2" })
  -- a keyword is a whole name: one inside a longer name is none
  local named = {}
  for _, case in ipairs({
    { "lua: `end` at the end of a name", "lua", { "local function clip(range_end)", "  return 1", "end" } },
    { "lua: `end` after an underscore, in a call", "lua", { "function f()", "  the_end()", "end" } },
    { "lua: `end` with a digit after it", "lua", { "function f()", "  x = t.end1", "end" } },
    { "sh: `done` at the end of a name", "sh", { "for f in *; do", "  n_done=1", "done" } },
    { "sh: `fi` at the start of a name", "sh", { "if a; then", "  fi_count=1", "fi" } },
  }) do
    if not grown(case[3], case[2]) then
      named[#named + 1] = case[1]
    end
  end
  check("a keyword inside a longer name is no keyword", named, {})
  local closing_keyword = require("crease.ranges.normalise").closing_keyword
  check("nor does a line that starts with such a name start with a closing word, or open a block", {
    closing_keyword("end_row = 1", "lua") == nil,
    closing_keyword("  end1()", "lua") == nil,
    closing_keyword("end", "lua"),
    closing_keyword("  end)", "lua"),
    closing_keyword("fi;", "sh"),
    opens_block("local do_it = 1", "lua"),
    opens_block("x = function()", "lua"),
  }, { true, true, "end", "end", "fi", false, true })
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
  -- A head is the part of a statement before its body. Two ranges that end
  -- on one line are not always that: the inner one may be the last link of
  -- a chain, or the last thing inside the outer one.
  local branches = {
    "let src = if self.cuda {",
    "    a()",
    "} else if self.cpp {",
    "    b()",
    "} else {",
    "    c()",
    "};",
  }
  check(
    "a chain the server answers whole has no head of its first links (rust-analyzer)",
    shapes({ { 0, 1 }, { 0, 6 }, { 2, 3 }, { 4, 5 } }, branches),
    "1..7 1..3 3..7 3..5 5..7"
  )
  check(
    "the same chain, its links alone: the same folds",
    shapes({ { 0, 1 }, { 2, 3 }, { 4, 5 } }, branches),
    "1..7 1..3 3..7 3..5 5..7"
  )
  check(
    "three links under a range that holds them all: no head of the first two",
    shapes({ { 0, 5 }, { 0, 1 }, { 2, 3 }, { 4, 5 } }, { "foo(a{", "  1,", "}, b{", "  2,", "}, c{", "  3,", "})" }),
    "1..7 1..3 3..7 3..5 5..7"
  )
  check(
    "two links and the whole: the first link is the head, and stays",
    shapes({ { 0, 1 }, { 0, 4 }, { 2, 3 } }, { "let x = if a {", "    1", "} else {", "    2", "};" }),
    "1..5 1..3 3..5"
  )
  check(
    "a clause that ends in a block has no head down to that block",
    shapes(
      { { 0, 7 }, { 1, 5 }, { 3, 4 }, { 6, 7 } },
      { "switch n {", "case 1:", "\tg()", "\tif err != nil {", "\t\tg()", "\t}", "case 2:", "\tg()", "}" }
    ),
    "1..9 2..6 4..6 7..8"
  )
  check(
    "a call whose last argument is a block has no head down to that argument",
    shapes({ { 0, 3 }, { 2, 3 } }, { "call(", "\t1,", "\tfunc() {", "\t\tg()", "\t})" }),
    "1..5 3..5"
  )
  check(
    "a chain of calls that ends in a block has no head down to its last call",
    shapes({ { 0, 4 }, { 2, 3 } }, { "let x = compiler", "    .env()", "    .and_then(|p| {", "        p", "    });" }),
    "1..5 3..5"
  )
  check(
    "wrapped parameters are a head whichever way they are found",
    shapes({ { 0, 5 }, { 0, 1 }, { 2, 5 } }, { "fn send(", "    a: u8,", ") -> R {", "    a", "    b", "}" }),
    "1..6 1..3 3..6"
  )
  check(
    "and where the server folds the function and its body alone, they get a fold of their own",
    shapes({ { 0, 3 }, { 2, 3 } }, { "fn send(", "    a: u8,", ") -> R {", "    a", "}" }),
    "1..5 1..3 3..5"
  )
  -- (decided: a body starts on a line that begins by closing or opening
  -- something. A brace at the end of a condition's last line is not told
  -- from a statement that begins there.)
  check(
    "a condition whose brace ends its last line has no fold of its own",
    shapes({ { 0, 3 }, { 2, 3 } }, { "if a &&", "    b &&", "    c {", "    return 1;", "}" }),
    "1..5 3..5"
  )
  check(
    "a last item that begins with a bracket is no body either: what holds it has a bracket of its own open",
    shapes({ { 0, 3 }, { 2, 3 } }, { "call(", "\t1,", "\t[]int{", "\t\t2,", "\t})" }),
    "1..5 3..5"
  )
  check(
    "a condition in brackets of its own, closed where the body opens, is a head still",
    shapes({ { 0, 3 }, { 2, 3 } }, { "if (cond(", "    x,", ")) {", "    body", "}" }),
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
  -- tags, as real JSX has them
  local nested = { "<div a>", "  <div b>", "    text", "  </div>", "</div>" }
  check(
    "elements of one name inside one another, each a line short of its closing tag: each takes its own",
    shapes({ { 0, 3 }, { 1, 2 } }, nested),
    "1..5 2..4"
  )
  check(
    "the same, each already on its closing tag: none takes the next one too",
    shapes({ { 0, 4 }, { 1, 3 } }, nested),
    "1..5 2..4"
  )
  check(
    "an element with children of its own name on a line each",
    shapes({ { 0, 3 } }, { "<div>", "  <div>a</div>", '  <div className="x" />', "  <div>b</div>", "</div>" }),
    "1..5"
  )
  check(
    "nor where a child of its name closes itself on its own line",
    shapes({ { 0, 4 }, { 1, 3 } }, { "<div>", "  <div>", '    <div className="x" />', "  </div>", "</div>" }),
    "1..5 2..4"
  )
  check(
    "a longer name is another name",
    shapes({ { 0, 4 }, { 1, 3 } }, { "<Tab>", "  <Tab>", "    <Table>x</Table>", "  </Tab>", "</Tab>" }),
    "1..5 2..4"
  )
  -- what stands in braces that close on the same line is an expression:
  -- it opens and closes no element beyond itself, and a `<` or `>` in it
  -- is no tag's
  check(
    "nor where that child holds an arrow",
    shapes({ { 0, 4 }, { 1, 3 } }, { "<div>", "  <div>", "    <div onClick={() => go()} />", "  </div>", "</div>" }),
    "1..5 2..4"
  )
  check(
    "a comparison in braces is no tag of the name",
    shapes({ { 0, 4 }, { 1, 3 } }, { "<b>", "  <b>", "    {a <b ? 1 : 2}", "  </b>", "</b>" }),
    "1..5 2..4"
  )
  check(
    "an element opened in braces that stay open takes its closing tag",
    shapes({ { 0, 1 } }, { "{open && <div>", "  x", "</div>}" }),
    "1..3"
  )
  check(
    "and one whose opening tag holds a value in braces",
    shapes({ { 0, 1 } }, { "<li key={item}>", "  text", "</li>" }),
    "1..3"
  )
  -- a range marked as running through its closer already (a syntax tree's
  -- node) is taken no further, whatever its lines look like: here a child
  -- that closes itself lines later reads as one still open
  check(
    "a range that came whole is not grown",
    shapes(
      { { 0, 6, whole = true }, { 1, 5, whole = true }, { 2, 4, whole = true } },
      { "<div>", "  <div>", "    <div", '      id="x"', "    />", "  </div>", "</div>" }
    ),
    "1..7 2..6 3..5"
  )
  check(
    "an element opened in mid-line takes its closing tag",
    shapes({ { 0, 1 } }, { "return <div>", "  text", "</div>;" }),
    "1..3"
  )
  check("a fragment opened in mid-line takes its `</>`", shapes({ { 0, 1 } }, { "{open && <>", "  x", "</>}" }), "1..3")
  check(
    "`</>` closes a fragment, and no tag with a name",
    shapes({ { 0, 3 }, { 2, 3 } }, { "{open && <>", "  <i>x</i>", "  <b", "    a>y</b>", "</>}" }),
    "1..5 3..4"
  )
  check(
    "a closing tag of another name closes nothing here",
    shapes({ { 0, 1 } }, { "<div>", "  text", "</span>" }),
    "1..2"
  )
  check(
    "a callback that ends on the line its tag ends on is no neighbour of the element's content",
    shapes(
      { { 0, 4 }, { 0, 2 }, { 1, 2 } },
      { "<button", "  onClick={() => {", "    go();", "  }}>", "  text", "</button>" }
    ),
    "1..6 1..4 2..4 4..6"
  )
  -- a body begins where a head ends. A range from the element's own first
  -- line that only stops a line short (a value that wraps, its closer not
  -- the first thing on the next line) is no head
  check(
    "a wrapped value that ends in mid-line gives the element no body from its last line",
    shapes({ { 0, 4 }, { 0, 2 } }, { "<li className={`a", "  ${b", '    ? "c"', '    : ""}`}>', "  text", "</li>" }),
    "1..6 1..3"
  )
  check(
    "of the ranges that begin where an element does, the one that holds the others is its head",
    shapes(
      { { 0, 5 }, { 0, 1 }, { 2, 3 }, { 0, 4 } },
      { "<Foo a={{", "  k: 1,", "}} b={[", "  1,", "]}>", "  text", "</Foo>" }
    ),
    "1..7 1..5 1..3 3..5 5..7"
  )
  check(
    "a head may end in mid-line with what opens the body after it: a bracket",
    shapes({ { 0, 2 }, { 0, 1 } }, { "func f(a int,", "\tb int) int {", "\treturn a", "}" }),
    "1..4 1..2 2..4"
  )
  check(
    "or the `>` that ends an opening tag",
    shapes({ { 0, 2 }, { 0, 1, whole = true } }, { "<li className={`a", "  ${b}`}>", "  text", "</li>" }),
    "1..4 1..2 2..4"
  )
  check(
    "the `>` of an arrow at a line's end ends no tag",
    shapes({ { 0, 3 }, { 0, 1 } }, { "<a b={1}", "  onClick={() =>", "    go()}>", "  x", "</a>" }),
    "1..5 1..2"
  )
  check(
    "an opening tag that wraps does: the content, from the line with its `>`",
    shapes({ { 0, 4 }, { 1, 1 }, { 0, 2 } }, { "<a", '  href="/"', ">", "  home", "</a>" }),
    "1..5 1..3 3..5"
  )
  -- what a syntax tree adds is held to what the server gave: a region of
  -- its own that crosses one of the server's ranges is dropped, for Vim
  -- holds no two folds that cross. A preprocessor conditional is a region
  -- to the tree and nothing to the server, and does not nest with braces:
  -- headers write `extern "C"` so (clangd's rows and the C parser's, from
  -- a real header)
  check(
    "a conditional from the syntax tree across the end of a block of the server's is dropped",
    shapes(
      { { 0, 2 }, { 2, 4, whole = true } },
      { 'extern "C" {', "void f(void);", "#if defined(__cplusplus)", '} // extern "C"', "#endif" }
    ),
    "1..4"
  )
  check(
    "and one across its beginning",
    shapes(
      { { 1, 4 }, { 0, 2, whole = true } },
      { "#if defined(__cplusplus)", 'extern "C" {', "#endif", "void f(void);", "void g(void);", "}" }
    ),
    "2..6"
  )
  check(
    "a region inside a range of the server's stays",
    shapes(
      { { 0, 4 }, { 1, 3, whole = true } },
      { "int f(void) {", "#ifdef DEBUG", '  puts("x");', "#endif", "  return 0;", "}" }
    ),
    "1..6 2..4"
  )
  check(
    "and one around a range of the server's",
    shapes({ { 1, 2 }, { 0, 4, whole = true } }, { "#ifndef H", "struct s {", "  int a;", "};", "#endif" }),
    "1..5 2..4"
  )
  check(
    "one that begins on the line a range of the server's ends on is its neighbour, and stays",
    shapes({ { 0, 1 }, { 2, 4, whole = true } }, { "call(", "  1,", ") || <div>", "  text", "</div>" }),
    "1..5 1..3 3..5"
  )
  check(
    "of two ranges of the server's that end on one line, it is enough that one is crossed",
    shapes({ { 0, 3 }, { 2, 3 }, { 1, 4, whole = true } }, { "a", "b", "c", "d", "e", "f" }),
    "1..4 3..4"
  )
  check(
    "and of two that begin on one line",
    shapes({ { 1, 5 }, { 1, 2 }, { 0, 3, whole = true } }, { "a", "b", "c", "d", "e", "f" }),
    "2..6 2..3"
  )
  check(
    "two ranges of the server's that cross are taken as they are given",
    shapes({ { 0, 3 }, { 2, 5 } }, { "a", "b", "c", "d", "e", "f" }),
    "1..4 3..6"
  )
  -- a server may fold preprocessor conditionals itself (clangd 23 does;
  -- these are its rows): each a line short of the directive that ends it,
  -- as it stops short of a bracket. The range grows onto that directive,
  -- and a conditional's branches are neighbours, as a shell's are
  local conditional = { "int f(void) {", "#ifdef DEBUG", '  puts("x");', "#endif", "  return 0;", "}" }
  check(
    "a conditional the server folds takes its #endif, and is the fold the syntax tree gives",
    shapes({ { 0, 4 }, { 1, 2 }, { 1, 3, whole = true } }, conditional),
    "1..6 2..4"
  )
  check("and with no syntax tree it takes it all the same", shapes({ { 0, 4 }, { 1, 2 } }, conditional), "1..6 2..4")
  check(
    "its branches fold link by link, as an if / elif / else of a shell's do",
    shapes(
      { { 0, 1 }, { 2, 3 }, { 4, 5 }, { 0, 6, whole = true } },
      { "#if A", "int a;", "#elif B", "int b;", "#else", "int c;", "#endif" }
    ),
    "1..7 1..3 3..7 3..5 5..7"
  )
  check(
    "a conditional inside a branch is that branch's, and the branch takes its own directive",
    shapes({ { 0, 4 }, { 1, 2 } }, { "#if A", "#  ifdef B", "x", "#  endif", "y", "#endif" }),
    "1..6 2..4"
  )
  check(
    "a conditional that has its #endif already takes no second one",
    shapes({ { 0, 3 }, { 1, 3 } }, { "#if A", "#if B", "int b;", "#endif", "#endif" }),
    "1..5 2..4"
  )
  -- (a conditional has branches, and no head and body: where the tree
  -- pairs a `#ifndef` with a nearer `#endif` than the server does, no fold
  -- is made from the one `#endif` to the other)
  check(
    "two conditionals from one line that end on two directives leave no fold between those",
    shapes({ { 0, 3 }, { 0, 3, whole = true }, { 1, 2 } }, { "#ifndef H", "#if A", "int a;", "#endif", "#endif" }),
    "1..5 1..4 2..4"
  )
  check("a range that begins with no directive takes none", shapes({ { 0, 1 } }, { "foo", "bar", "#endif" }), "1..2")
  check(
    "nor one that begins with none and holds a conditional left open",
    shapes({ { 0, 2 } }, { "foo", "#if A", "bar", "#endif" }),
    "1..3"
  )
  check(
    "a conditional with an #else in it that has its #endif takes no second one",
    shapes({ { 1, 5 } }, { "#if A", "#if B", "b", "#else", "c", "#endif", "#endif" }),
    "2..6"
  )
  check(
    "nor does a comment that reads like one",
    shapes({ { 0, 1, kind = "comment" } }, { "#if this were code", "# it would be", "#else" }),
    "1..2"
  )
  -- two of the server's own ranges may then cross: a conditional around
  -- nothing but `} catch (...) { }`, and the try block. The conditional
  -- goes, whoever gave it: the block is the language's
  check(
    "a conditional of the server's that crosses a block of the server's is dropped",
    shapes({ { 0, 8 }, { 1, 2 }, { 2, 5 }, { 5, 7 } }, {
      "  if (a) {",
      "#if EXCEPTIONS",
      "    try {",
      "#endif",
      "      work();",
      "#if EXCEPTIONS",
      "    } catch (...) {",
      "    }",
      "#endif",
      "  }",
    }),
    "1..10 3..7"
  )
  check(
    "a region of the syntax tree's that crosses a conditional of the server's is dropped",
    shapes(
      { { 0, 5 }, { 2, 3 }, { 3, 5, whole = true } },
      { "#if A", "int a;", "#if B", "int b;", "#endif", "int c;", "#endif" }
    ),
    "1..7 3..5"
  )
  -- a server may give ranges that end on their closers and begin where
  -- their first part does (nixd does; these are its rows for a lambda
  -- over a `let`). The lambda has no head across the `let`, which begins
  -- inside such a head and ends where the lambda does: they would cross.
  -- And the first binding is no head of the bindings: its last line is
  -- nothing but its closer, and no body begins there
  local over_let = {
    "outputs = { self }:",
    "  let",
    "    a = {",
    "      x = 1;",
    "    };",
    "    b = 2;",
    "  in",
    "  {",
    "    inherit a b;",
    "  };",
  }
  check(
    "a lambda over a let, as nixd answers: the let's own head, and no fold that crosses another",
    shapes({ { 0, 9 }, { 1, 9 }, { 2, 5 }, { 2, 4 }, { 7, 9 } }, over_let),
    "1..10 2..10 2..8 3..6 3..5 8..10"
  )
  check(
    "no head across a range that begins inside it and ends where the outer one does",
    shapes({ { 0, 9 }, { 1, 9 }, { 7, 9 } }, over_let),
    "1..10 2..10 2..8 8..10"
  )
  check(
    "a first part whose last line is nothing but its closer is no head: no body after it",
    shapes({ { 2, 5 }, { 2, 4 } }, over_let),
    "3..6 3..5"
  )
  check(
    "one whose last line goes on after its closer is a head still, though it opens nothing there",
    shapes({ { 0, 6 }, { 0, 1 } }, { "fn f(", "    a: T,", ") -> R", "where", "    T: X,", "{", "    a", "}" }),
    "1..8 1..3 3..8"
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
  -- (each range's rows as a fold, for whoever asks which fold is whose)
  local function dealt(list, owners)
    local rows, out = {}, {}
    ranges.resolve(list, owners, rows)
    for _, r in ipairs(list) do
      out[#out + 1] = rows[r] and (rows[r].s + 1 .. ".." .. rows[r].e + 1) or "none"
    end
    return table.concat(out, " ")
  end
  check(
    "resolve says which rows each range has as a fold: the one left with one row none, two with the same rows both",
    {
      dealt({ { s = 0, e = 1 }, { s = 1, e = 3 } }, { [1] = "start" }),
      dealt({ { s = 0, e = 5 }, { s = 0, e = 2 }, { s = 2, e = 5 }, { s = 3, e = 5 } }, {}),
      dealt({ { s = 0, e = 2 }, { s = 2, e = 5 } }, { [2] = "start" }),
    },
    { "none 2..4", "1..6 1..3 4..6 4..6", "1..2 3..6" }
  )
  -- levels: neighbours at one depth need the first one's end marked, or Vim
  -- sees a single fold
  local lv = ranges.levels({ { s = 0, e = 1 }, { s = 2, e = 3 } })
  local out = {}
  for row = 0, 3 do
    out[#out + 1] = (lv[row][2] or "") .. lv[row][1]
  end
  check("a fold's end is marked when the next row is as deep", table.concat(out, " "), ">1 <1 >1 1")
  -- more ranges one inside another than Vim holds levels
  local normalise = require("crease.ranges.normalise")
  local nest = {}
  for i = 1, 23 do
    nest[i] = { s = i, e = 100 - i }
  end
  nest[#nest + 1] = { s = 30, e = 40 } -- inside all 23
  nest[#nest + 1] = { s = 200, e = 210 } -- beside them
  local function rows(list)
    return vim.tbl_map(function(r)
      return r.s .. ".." .. r.e
    end, list)
  end
  local kept = normalise.shallow(nest)
  check("ranges inside twenty others are no folds: the twenty outermost stay, and what lies beside them", {
    #kept,
    rows(kept)[20],
    rows(kept)[21],
  }, { 21, "20..80", "200..210" })
  check(
    "a range that only shares a row with another is beside it, not inside",
    rows(normalise.shallow({ { s = 1, e = 5 }, { s = 5, e = 9 }, { s = 2, e = 4 }, { s = 6, e = 8 } }, 1)),
    { "1..5", "5..9" }
  )
  local few = { { s = 1, e = 9 }, { s = 2, e = 8 } }
  check("with nothing too deep the list is the one given", normalise.shallow(few) == few, true)
end)
