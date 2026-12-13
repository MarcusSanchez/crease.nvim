-- Fold shapes in TSX, with vtsls: an element folds through its closing
-- tag, a wrapped opening tag through its `/>` or `>`, a class through its
-- brace; each fold line shows the closer.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local ranges = require("crease.ranges")

require("crease").setup()
vim.lsp.enable("vtsls")
lib.suite({ server = "vtsls", dir = "tsx", file = "page.tsx", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/helpers/shapes.lua")(t)
  -- (the elements the server leaves out are treesitter's to add, and what
  -- a fold line goes on with is asked of the syntax tree: these are the
  -- shapes with vtsls and a parser both)
  if not vim.treesitter.language.add("tsx") then
    lib.skip("no treesitter parser for tsx")
  end
  check("folds come from vtsls", s.ranges(60000), true)
  check("the fold expression is the plugin's", vim.wo.foldexpr, "v:lua.require'crease'.foldexpr()")

  --- Toggle at a line, everything else open.
  local function fold(l)
    vim.cmd("normal! zR")
    s.fold(l)
  end
  --- The closed fold a line is in, and what it reads as without its indent.
  local function shape(l)
    local first = vim.fn.foldclosed(l)
    return first .. ".." .. vim.fn.foldclosedend(l) .. " " .. (first > 0 and s.text(first):gsub("^%s+", "") or "(open)")
  end
  fold(9)
  check("a class folds through its brace", shape(9), "8..14 export class Store { ... }")
  fold(26)
  check("an element's content alone, from its >", shape(26), "25..27 > ... </header>")
  vim.cmd("normal! 19G")
  ranges.toggle()
  check(
    "then its attributes: the whole element through the closing tag",
    shape(19),
    "19..27 <header ... > ... </header>"
  )
  fold(19)
  check("a wrapped opening tag folds its attributes through >", shape(19), "19..25 <header ... >")
  fold(21)
  check("a className call folds on its own", shape(21), "20..23 className={cn( ... )}")
  fold(29)
  check("a self-closing tag folds through />", shape(29), "28..31 <Hero ... />")
  fold(33)
  check("a self-closing tag the server skips (treesitter knows it)", shape(33), "32..35 <script ... />")
  fold(41)
  check("an element with wrapped attributes: its content alone, from the >", shape(41), "40..42 > ... </a>")
  check("the attributes stay open above it", vim.fn.foldclosed(38), -1)
  vim.cmd("normal! 38G")
  ranges.toggle()
  check("folding the attributes over the folded content: the whole element", shape(38), "37..42 <a ... > ... </a>")
  fold(38)
  check("its attribute list on its own", shape(38), "37..40 <a ... >")
  check("the content stays open under it", vim.fn.foldclosed(41), -1)
  vim.cmd("normal! 41G")
  ranges.toggle()
  check("folding the content over the folded attributes: the whole element", shape(41), "37..42 <a ... > ... </a>")
  fold(46)
  check("a nested element", shape(46), "45..47 <li key={item}> ... </li>")
  fold(44)
  check("a map callback", shape(44), "44..48 {items.map((item) => ( ... ))}")
  fold(50)
  check("a conditional", shape(50), "50..54 {open && ( ... )}")
  fold(51)
  check("the element inside it", shape(51), "51..53 <aside> ... </aside>")
  fold(56)
  check("a fragment folds through </>", shape(56), "55..58 <> ... </>")
  fold(65)
  check("an arrow component's element", shape(65), '64..66 <div className="card"> ... </div>')
  fold(63)
  check("the arrow component", shape(63), "63..67 const Card = ({ title }: { title: string }) => ( ... );")
  fold(18)
  check("the root element", shape(18), '18..59 <main className="flex flex-col"> ... </main>')

  -- the closing tag on the fold line keeps the colours it has when open
  local pieces = s.pieces(18)
  check("the closing tag keeps its colours on the fold line", pieces[#pieces], { ">", "@tag.delimiter.tsx" })
  -- (the fixture has no types for its elements: the server has an error
  -- on every tag of it, and the fold line shows them as the open lines do)
  vim.wait(20000, function()
    return #vim.diagnostic.get(0, { lnum = 17 }) > 0 and #vim.diagnostic.get(0, { lnum = 58 }) > 0
  end, 50)
  check("the server's errors on both tags of the root and inside it: on each tag's text, and on the dots", {
    #vim.diagnostic.get(0, { lnum = 17 }) > 0,
    s.underlined(18),
  }, { true, { '<main className="flex flex-col">', "...", "</main>" } })
  --- The pieces of the closed fold at a line that nothing colours, and how
  --- many pieces there are to see (`<main className="flex flex-col"> ...
  --- </main>` is ten, `<a ... > ... </a>` eight): every visible one should have a colour
  --- of its own (attribute names and tag names are captured twice, once by
  --- a helper that carries none).
  local function uncoloured(l)
    local got
    _G.crease_test_tsx = function()
      got = require("crease").foldtext()
      return got
    end
    -- (with the cursor off the fold: the caret's cell would be drawn as
    -- the caret, over whatever colour it has)
    local was, at = vim.wo.foldtext, vim.api.nvim_win_get_cursor(0)
    vim.api.nvim_win_set_cursor(0, { vim.fn.line("$"), 0 })
    vim.wo[0][0].foldtext = "v:lua.crease_test_tsx()"
    vim.fn.foldtextresult(l)
    vim.wo[0][0].foldtext = was
    vim.api.nvim_win_set_cursor(0, at)
    local out, visible = {}, 0
    for _, piece in ipairs(got or {}) do
      visible = visible + (piece[1]:match("^%s*$") and 0 or 1)
      local coloured = false
      for _, group in ipairs(type(piece[2]) == "table" and piece[2] or { piece[2] }) do
        if group ~= "CreaseText" and group ~= "Folded" then
          local hl = vim.api.nvim_get_hl(0, { name = group, link = false })
          coloured = coloured or hl.fg ~= nil
        end
      end
      if not piece[1]:match("^%s*$") and not coloured then
        out[#out + 1] = piece[1]
      end
    end
    return { table.concat(out, " "), visible }
  end
  check("no piece of the root element's fold line is left without a colour", uncoloured(18), { "", 10 })
  -- (the whole element: its content folded, then its attributes over it)
  vim.cmd("normal! zR")
  vim.cmd("normal! 41G")
  ranges.toggle()
  vim.cmd("normal! 38G")
  ranges.toggle()
  check("nor of the <a> fold line", { s.span(37), uncoloured(37) }, { "37..42", { "", 8 } })
  vim.cmd("normal! zR")

  -- what treesitter adds to the server's own folds: the one tag vtsls
  -- skips. (A wrapped opening tag is the server's: it gives the attribute
  -- list, which grows into the tag.)
  local function spans(list)
    local out = {}
    for _, r in ipairs(list) do
      out[#out + 1] = (r.s and r.s + 1 or r[1]) .. ".." .. (r.e and r.e + 1 or r[2])
    end
    return out
  end
  local answer = t.request("textDocument/foldingRange", { textDocument = vim.lsp.util.make_text_document_params(0) })
  local alone = {}
  for _, span in ipairs(spans(ranges.normalise(answer, vim.api.nvim_buf_get_lines(0, 0, -1, false), vim.bo.filetype))) do
    alone[span] = true
  end
  local added = vim.tbl_filter(function(span)
    return not alone[span]
  end, spans(ranges.ranges(0)))
  check("of the fixture's folds, these are treesitter's and not the server's", added, { "32..35" })

  --- A file of the lines beside the fixture, shown, its folds from vtsls.
  local function file(name, lines)
    vim.fn.writefile(lines, name)
    vim.cmd.edit(name)
    vim.bo.tabstop = 4
    assert(s.ranges(30000), name .. ": no folds from vtsls")
    return vim.api.nvim_get_current_buf()
  end
  --- Back to the fixture, the file gone.
  local function done(buf, name)
    vim.cmd("normal! zR")
    vim.cmd("buffer page.tsx")
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.fn.delete(name)
  end
  --- The pieces of the fold line for lines first..last that do not hold
  --- what stands at their place in the buffer.
  local unsound = s.unsound

  -- lines indented with tabs: a place in the line is not a place in what
  -- is drawn, and the parser's pieces have to be cut by the first
  local buf = file("tabs.tsx", {
    "export const T = () => (", -- 1
    "\t<div>", --                  2
    "\t\t<p>", --                 3
    "\t\t\ttext", --             4
    "\t\t</p>", --                5
    "\t</div>", --                 6
    ");", --                        7
  })
  s.shape("an element indented with two tabs", 4, "3..5", "        <p> ... </p>")
  check("each piece of it stands for what is in the buffer", unsound(buf, 3, 5), {})
  s.shape("the element around it, from its own line", 2, "2..6", "    <div> ... </div>")
  check("and each piece of that", unsound(buf, 2, 6), {})
  done(buf, "tabs.tsx")

  -- shapes the checks above do not have
  buf = file("more.tsx", {
    "import {", --                                                    1
    "  useState,", --                                                 2
    "  useEffect,", --                                                3
    '} from "react";', --                                             4
    'import type { ReactNode } from "react";', --                     5
    "", --                                                            6
    "interface Props {", --                                           7
    "  title: string;", --                                            8
    "  children?: ReactNode;", --                                     9
    "}", --                                                          10
    "", --                                                           11
    "enum Mode {", --                                                12
    "  Light,", --                                                   13
    "  Dark,", --                                                    14
    "}", --                                                          15
    "", --                                                           16
    "/**", --                                                        17
    " * Says which.", --                                             18
    " */", --                                                        19
    "export function pick(", --                                      20
    "  mode: Mode,", --                                              21
    "  fallback: string,", --                                        22
    "): string {", --                                                23
    "  switch (mode) {", --                                          24
    "    case Mode.Light:", --                                       25
    '      return "light";', --                                      26
    "    case Mode.Dark: {", --                                      27
    '      const name = "dark";', --                                 28
    "      return name;", --                                         29
    "    }", --                                                      30
    "    default:", --                                               31
    "      return fallback;", --                                     32
    "  }", --                                                        33
    "}", --                                                          34
    "", --                                                           35
    "export async function load(url: string): Promise<string> {", -- 36
    "  try {", --                                                    37
    "    const res = await fetch(url);", --                          38
    "    return await res.text();", --                               39
    "  } catch (e) {", --                                            40
    "    console.error(e);", --                                      41
    '    return "";', --                                             42
    "  } finally {", --                                              43
    '    console.log("done");', --                                   44
    "  }", --                                                        45
    "}", --                                                          46
    "", --                                                           47
    "export function rank(n: number): string {", --                  48
    "  if (n > 10) {", --                                            49
    '    return "high";', --                                         50
    "  } else if (n > 5) {", --                                      51
    '    return "mid";', --                                          52
    "  } else {", --                                                 53
    '    return "low";', --                                          54
    "  }", --                                                        55
    "}", --                                                          56
    "", --                                                           57
    "export const Panel = ({ title, children }: Props) => {", --     58
    "  const [open, setOpen] = useState(false);", --                 59
    "  useEffect(() => {", --                                        60
    "    setOpen(true);", --                                         61
    "  }, []);", --                                                  62
    "  return open ? (", --                                          63
    "    <section>", --                                              64
    "      <h2>{title}</h2>", --                                     65
    "      {children}", --                                           66
    "    </section>", --                                             67
    "  ) : (", --                                                    68
    "    <button", --                                                69
    "      onClick={() => setOpen(true)}", --                        70
    "    >", --                                                      71
    "      {title}", --                                              72
    "    </button>", --                                              73
    "  );", --                                                       74
    "};", --                                                         75
  })
  check("a run of imports is folded as the file opens", s.span(2), "1..5")
  check("and reads as a run of imports, though the first of them wraps", s.text(1), "import ...")
  s.shape("an interface", 8, "7..10", "interface Props { ... }")
  s.shape("an enum", 13, "12..15", "enum Mode { ... }")
  s.shape("a doc comment", 18, "17..19", "/** ... */")
  -- (the server has one range for a function and none for its parameters:
  -- those, and the body from the line they end on, are the syntax tree's)
  s.shape("a function's wrapped parameters, apart from its body", 21, "20..23", "export function pick( ... ): string {")
  s.shape("its body, from the line the parameters end on", 23, "23..34", "): string { ... }")
  vim.cmd("normal! 21G")
  ranges.toggle()
  check(
    "the parameters folded over the folded body: the function on one line",
    s.span(21) .. " " .. s.text(20),
    "20..34 export function pick( ... ): string { ... }"
  )
  -- (a comment the server names is closed by a key, as above, and by no
  -- level: after every fold is closed it is open, the function under it
  -- and the imports closed)
  -- (an idle moment first, as after any key that is typed: this suite's
  -- own Neovim has had none since the fold commands above)
  vim.cmd("normal! zR")
  vim.api.nvim_exec_autocmds("SafeState", {})
  vim.cmd("normal! zM")
  vim.api.nvim_exec_autocmds("SafeState", {})
  check(
    "every fold closed by zM: the doc comment is open still, the imports and the function closed",
    { s.span(18), s.span(2), s.span(21) },
    { "-1..-1", "1..5", "20..34" }
  )
  vim.cmd("normal! zR")
  s.shape("a switch, from its own line", 24, "24..33", "  switch (mode) { ... }")
  s.shape("a clause, which nothing closes", 26, "25..26", "    case Mode.Light: ...")
  s.shape("a clause that is a block", 28, "27..30", "    case Mode.Dark: { ... }")
  s.shape("the default clause", 32, "31..32", "    default: ...")
  s.shape("a try block folds through the line its catch begins on", 38, "37..40", "  try { ... } catch (e) {")
  vim.cmd("normal! zR")
  s.fold(38)
  s.fold(41)
  check(
    "try, then catch: the two are one fold, and finally is left open",
    s.span(38) .. " " .. s.text(37),
    "37..43   try { ... } catch (e) { ... } finally {"
  )
  s.fold(44)
  check(
    "and finally after them: the whole of try, catch and finally",
    s.span(38) .. " " .. s.text(37),
    "37..45   try { ... } catch (e) { ... } finally { ... }"
  )
  vim.cmd("normal! zR")
  s.fold(41)
  s.fold(44)
  check(
    "catch, then finally: the last two",
    s.span(41) .. " " .. s.text(40),
    "40..45   } catch (e) { ... } finally { ... }"
  )
  s.shape("one branch of three", 50, "49..51", "  if (n > 10) { ... } else if (n > 5) {")
  vim.cmd("normal! zR")
  s.fold(50)
  s.fold(52)
  check(
    "if, then else if: the two are one fold, and the else is left open",
    s.span(50) .. " " .. s.text(49),
    "49..53   if (n > 10) { ... } else if (n > 5) { ... } else {"
  )
  s.fold(54)
  check(
    "and the else after them: the whole chain",
    s.span(50) .. " " .. s.text(49),
    "49..55   if (n > 10) { ... } else if (n > 5) { ... } else { ... }"
  )
  s.shape("a callback and the arguments after it", 61, "60..62", "  useEffect(() => { ... }, []);")
  s.shape("one arm of a conditional", 63, "63..68", "  return open ? ( ... ) : (")
  vim.cmd("normal! zR")
  s.fold(63)
  s.fold(74) -- (the second arm's last line: in it and in nothing smaller)
  check(
    "both arms: the whole conditional",
    s.span(63) .. " " .. s.text(63),
    "63..74   return open ? ( ... ) : ( ... );"
  )
  s.shape("an element in an arm", 65, "64..67", "    <section> ... </section>")
  s.shape("a wrapped opening tag in an arm", 70, "69..71", "    <button ... >")
  s.shape("the content after it", 72, "71..73", "    > ... </button>")
  s.shape(
    "an arrow function with a body",
    59,
    "58..75",
    "export const Panel = ({ title, children }: Props) => { ... };"
  )
  local wrong = {}
  for _, r in ipairs(ranges.ranges(0)) do
    for _, w in ipairs(unsound(buf, r[1], r[2])) do
      wrong[#wrong + 1] = r[1] .. ".." .. r[2] .. ": " .. w
    end
  end
  check("every fold line of the file stands for what is in the buffer", wrong, {})
  done(buf, "more.tsx")

  -- A function's head that wraps: its parameters fold apart from its
  -- body, and each ` ... ` a fold line shows is one press of the key.
  buf = file("heads.tsx", {
    "export async function wrappedReturn(", -- 1
    "  id: string,", --                        2
    "  retries: number,", --                   3
    "): Promise<{", --                         4
    "  ok: boolean;", --                       5
    "  value: string;", --                     6
    "}> {", --                                 7
    "  const value = id.repeat(retries);", --  8
    "  return { ok: true, value };", --        9
    "}", --                                   10
    "", --                                    11
    "export function destructured({", --      12
    "  items,", --                            13
    "  open,", --                             14
    "}: {", --                                15
    "  items: string[];", --                  16
    "  open: boolean;", --                    17
    "}) {", --                                18
    "  const count = items.length;", --       19
    "  return open ? count : 0;", --          20
    "}", --                                   21
    "", --                                    22
    "export const arrow = (", --              23
    "  title: string,", --                    24
    "  count: number,", --                    25
    "): string => {", --                      26
    "  const label = title.trim();", --       27
    "  return label + count;", --             28
    "};", --                                  29
    "", --                                    30
    "export async function prom(", --         31
    "  a: number,", --                        32
    "): Promise<", --                         33
    "  Array<string>", --                     34
    "> {", --                                 35
    "  return [String(a)];", --               36
    "}", --                                   37
  })
  s.shape(
    "wrapped parameters before a return type that wraps too",
    2,
    "1..4",
    "export async function wrappedReturn( ... ): Promise<{"
  )
  s.shape("the return type alone", 5, "4..7", "): Promise<{ ... }> {")
  s.shape("the body alone, from the line the return type ends on", 8, "7..10", "}> { ... }")
  vim.cmd("normal! 5G")
  ranges.toggle()
  vim.cmd("normal! 2G")
  ranges.toggle()
  check(
    "the body, the return type, the parameters, one press each: the function on one line",
    s.span(2) .. " " .. s.text(1),
    "1..10 export async function wrappedReturn( ... ): Promise<{ ... }> { ... }"
  )
  s.shape(
    "parameters taken apart in the brackets, from the server",
    13,
    "12..15",
    "export function destructured({ ... }: {"
  )
  s.shape("their type written out", 16, "15..18", "}: { ... }) {")
  s.shape("and the body alone after both", 19, "18..21", "}) { ... }")
  s.shape("an arrow function's wrapped parameters", 24, "23..26", "export const arrow = ( ... ): string => {")
  -- (a return type the server has no fold for: the syntax tree's, in a
  -- file of TSX as in one of TypeScript)
  s.shape(
    "wrapped parameters before a return type in angle brackets",
    32,
    "31..33",
    "export async function prom( ... ): Promise<"
  )
  s.shape("that return type alone", 34, "33..35", "): Promise< ... > {")
  s.shape("the body after it", 36, "35..37", "> { ... }")
  s.shape("its body", 27, "26..29", "): string => { ... };")
  wrong = {}
  for _, r in ipairs(ranges.ranges(0)) do
    for _, w in ipairs(unsound(buf, r[1], r[2])) do
      wrong[#wrong + 1] = r[1] .. ".." .. r[2] .. ": " .. w
    end
  end
  check("every fold line of that file stands for what is in the buffer", wrong, {})
  done(buf, "heads.tsx")

  -- the same in a file of TypeScript, whose parser is another
  if vim.treesitter.language.add("typescript") then
    buf = file("heads.ts", {
      "export class Service {", --                   1
      "  constructor(", --                           2
      "    private readonly name: string,", --       3
      "    private readonly size: number,", --       4
      "  ) {}", --                                   5
      "", --                                         6
      "  run(", --                                   7
      "    input: string,", --                       8
      "    times: number,", --                       9
      "  ): string {", --                           10
      "    const out = input.repeat(times);", --    11
      "    return this.name + out + this.size;", -- 12
      "  }", --                                     13
      "}", --                                       14
      "", --                                        15
      "export interface Api {", --                  16
      "  fetch(", --                                17
      "    url: string,", --                        18
      "    retries: number,", --                    19
      "  ): Promise<string>;", --                   20
      "  name: string;", --                         21
      "}", --                                       22
      "", --                                        23
      "export type Handler = (", --                 24
      "  event: string,", --                        25
      "  payload: unknown,", --                     26
      ") => void;", --                              27
      "", --                                        28
      "const list = [1, 2, 3].map(", --             29
      "  (", --                                     30
      "    value,", --                              31
      "    index,", --                              32
      "  ) => {", --                                33
      "    const doubled = value * 2;", --          34
      "    return doubled + index;", --             35
      "  },", --                                    36
      ");", --                                      37
      "", --                                        38
      "export async function prom(", --             39
      "  a: number,", --                            40
      "): Promise<", --                             41
      "  Array<string>", --                         42
      "> {", --                                     43
      "  return [String(a)];", --                   44
      "}", --                                       45
      "", --                                        46
      "export function either(", --                 47
      "  a: number,", --                            48
      "):", --                                      49
      "  | string", --                              50
      "  | number {", --                            51
      "  return a;", --                             52
      "}", --                                       53
    })
    s.shape("a constructor with nothing in its body: one fold", 3, "2..5", "  constructor( ... ) {}")
    s.shape("a method's wrapped parameters", 8, "7..10", "  run( ... ): string {")
    s.shape("a method's body", 11, "10..13", "  ): string { ... }")
    s.shape(
      "the parameters of a method an interface names, which had no fold",
      18,
      "17..20",
      "  fetch( ... ): Promise<string>;"
    )
    s.shape("the parameters of a function's type", 25, "24..27", "export type Handler = ( ... ) => void;")
    s.shape("a callback's wrapped parameters", 31, "30..33", "  ( ... ) => {")
    s.shape("a callback's body", 34, "33..36", "  ) => { ... },")
    -- (a return type that wraps and is nothing the server has a fold
    -- for: a fold of its own between the parameters and the body)
    s.shape(
      "wrapped parameters before a return type in angle brackets",
      40,
      "39..41",
      "export async function prom( ... ): Promise<"
    )
    s.shape("that return type alone", 42, "41..43", "): Promise< ... > {")
    s.shape("the body after it", 44, "43..45", "> { ... }")
    vim.cmd("normal! 42G")
    ranges.toggle()
    vim.cmd("normal! 40G")
    ranges.toggle()
    check(
      "the three, one press each: the function on one line",
      s.span(40) .. " " .. s.text(39),
      "39..45 export async function prom( ... ): Promise< ... > { ... }"
    )
    s.shape(
      "a return type of alternatives, one to a line: the parameters alone",
      48,
      "47..49",
      "export function either( ... ):"
    )
    s.shape("the alternatives alone", 50, "49..51", "): ...")
    done(buf, "heads.ts")
  else
    t.skip("no treesitter parser for typescript: its shapes are not tried")
  end

  -- and in JavaScript
  buf = file("heads.js", {
    "export function wrapped(", --      1
    "  title,", --                      2
    "  count,", --                      3
    ") {", --                           4
    "  const label = title.trim();", -- 5
    "  return label + count;", --       6
    "}", --                             7
  })
  if vim.treesitter.language.add("javascript") then
    s.shape("wrapped parameters in JavaScript", 2, "1..4", "export function wrapped( ... ) {")
    s.shape("the body under them", 5, "4..7", ") { ... }")
  else
    t.skip("no treesitter parser for javascript: its shapes are not tried")
  end
  done(buf, "heads.js")

  --- The folds of the current buffer that do not close on their own lines,
  --- by the toggle's own path.
  local function unclosed(b)
    local out = {}
    for _, r in ipairs(ranges.ranges(0)) do
      vim.cmd("normal! zR")
      local from, to = ranges.fold(b, vim.api.nvim_get_current_win(), r[1] - 1, r[2] - 1)
      if not (from == r[1] and to == r[2] and require("crease.window.folds").close_exact(from, to)) then
        out[#out + 1] = r[1] .. ".." .. r[2]
      end
    end
    vim.cmd("normal! zR")
    return out
  end

  -- elements of one name inside one another: what treesitter adds ends
  -- on each element's own closing tag already, and is the fold the server
  -- gives a line short of it
  buf = file("nested.tsx", {
    "export const N = () => (", -- 1
    '  <div className="a">', --    2
    '    <div className="b">', --  3
    '      <div className="c">', -- 4
    "        text", --             5
    "      </div>", --             6
    "    </div>", --               7
    "  </div>", --                 8
    ");", --                       9
  })
  check("elements of one name inside one another: a fold each, and each closes", {
    table.concat(spans(ranges.ranges(0)), " "),
    unclosed(buf),
  }, { "1..9 2..8 3..7 4..6", {} })
  done(buf, "nested.tsx")

  -- an opening tag whose last attribute wraps and ends on the line with
  -- the tag's `>`: the server's range for the value stops a line short,
  -- where nothing closes it, and is no head for the element's content
  buf = file("wrapped.tsx", {
    "export const W = ({ a, b }: { a: boolean; b: boolean }) => (", -- 1
    "  <ul>", --                                                        2
    "    <li className={`one two", --                                   3
    "      ${a", --                                                     4
    '        ? "three"', --                                             5
    "        : b", --                                                   6
    '        ? "four"', --                                              7
    '        : ""}`}>', --                                              8
    "      text", --                                                    9
    "    </li>", --                                                    10
    "  </ul>", --                                                      11
    ");", --                                                           12
  })
  check("a tag whose last attribute wraps on to the line with its `>`: every fold closes", unclosed(buf), {})
  s.shape("the content after such a tag", 9, "8..10", '        : ""}`}> ... </li>')
  done(buf, "wrapped.tsx")

  -- tags as real files have them, by what vtsls itself answers: an element
  -- and a fragment opened in mid-line, a callback that ends on the line
  -- its tag ends on, an element whose child of the same name closes
  -- itself with an arrow in it, a last argument that begins with a bracket
  buf = file("mixed.tsx", {
    "export const C = ({ open, go }: { open: boolean; go: () => void }) => {", -- 1
    "  if (open) {", --                                                           2
    "    return <div>", --                                                        3
    "      text", --                                                              4
    "    </div>;", --                                                             5
    "  }", --                                                                     6
    "  return (", --                                                              7
    "    <div>", --                                                               8
    "      <button", --                                                           9
    '        className="b"', --                                                  10
    "        onClick={() => {", --                                               11
    "          go();", --                                                        12
    "        }}>", --                                                            13
    "        text", --                                                           14
    "      </button>", --                                                        15
    "      {open && <>", --                                                      16
    "        <i>x</i>", --                                                       17
    "        <b", --                                                             18
    '          title="t">y</b>', --                                              19
    "      </>}", --                                                             20
    "      <div>", --                                                            21
    "        <div onClick={() => go()} />", --                                   22
    "      </div>", --                                                           23
    "      {String(", --                                                         24
    "        1,", --                                                             25
    "        [", --                                                              26
    "          2,", --                                                           27
    "          3,", --                                                           28
    "        ])}", --                                                            29
    "    </div>", --                                                             30
    "  );", --                                                                   31
    "};", --                                                                     32
  })
  check("tags as real files have them: no fold crosses another, and each closes", {
    table.concat(spans(ranges.ranges(0)), " "),
    unclosed(buf),
  }, { "1..32 2..6 3..5 7..31 8..30 9..15 9..13 11..13 13..15 16..20 18..19 21..23 24..29 26..29", {} })
  s.shape("a callback that ends on the line its tag ends on", 12, "11..13", "        onClick={() => { ... }}>")
  s.shape("the content after that tag", 14, "13..15", "        }}> ... </button>")
  s.shape("an element whose child of its name closes itself, an arrow in it", 22, "21..23", "      <div> ... </div>")
  s.shape("a last argument that begins with a bracket", 27, "26..29", "        [ ... ])}")
  -- what follows a closing tag on its line is shown with it
  s.shape("an element opened in mid-line, with what follows its closing tag", 4, "3..5", "    return <div> ... </div>;")
  s.shape("a fragment opened in braces, with the closing brace", 17, "16..20", "      {open && <> ... </>}")
  -- a tag whose `>` ends its last attribute's line reads through that
  -- line, and the attribute list the server gives is the tag's fold
  s.shape("a tag whose `>` ends its last attribute's line", 9, "9..13", "      <button ... }}>")
  s.shape("its attributes are in the tag's fold", 10, "9..13", "      <button ... }}>")
  done(buf, "mixed.tsx")

  -- vtsls and no parser for TSX, as on a Neovim with nothing added but the
  -- server: no element is treesitter's to add, and where a tag ends is
  -- said by the folds inside the fold
  vim.treesitter.language.register("crease_test_none", "typescriptreact")
  buf = file("bare.tsx", {
    "export const B = () => (", -- 1
    "  <main>", --                 2
    "    <a", --                   3
    '      href="/"', --           4
    '      rel="home"', --         5
    "    >", --                    6
    "      home", --               7
    "    </a>", --                 8
    "    <img", --                 9
    '      src="x"', --           10
    '      alt=""', --            11
    "    />", --                  12
    "  </main>", --               13
    ");", --                      14
  })
  check("without a parser: treesitter colours nothing, vtsls folds", {
    vim.treesitter.highlighter.active[buf] ~= nil,
    ranges.has(buf),
  }, { false, true })
  s.shape("without a parser: an element", 2, "2..13", "  <main> ... </main>")
  s.shape("without a parser: a wrapped opening tag", 4, "3..6", "    <a ... >")
  s.shape("without a parser: the content after it", 7, "6..8", "    > ... </a>")
  vim.cmd("normal! zR")
  s.fold(7)
  s.fold(4)
  check("without a parser: the whole element", s.span(4) .. " " .. s.text(3), "3..8     <a ... > ... </a>")
  s.shape("without a parser: a tag that closes itself", 10, "9..12", "    <img ... />")
  done(buf, "bare.tsx")
  -- (the same with the tag's `>` at the end of its last attribute's line,
  -- that attribute the tag's only one)
  buf = file("bare_end.tsx", {
    "export const D = ({ go }: { go: () => void }) => (", -- 1
    "  <button", --                                           2
    "    onClick={() => {", --                                3
    "      go();", --                                         4
    "    }}>", --                                             5
    "    text", --                                            6
    "  </button>", --                                         7
    ");", --                                                  8
  })
  s.shape("without a parser: a tag whose `>` ends its last attribute's line", 2, "2..5", "  <button ... }}>")
  s.shape("without a parser: the callback in it", 4, "3..5", "    onClick={() => { ... }}>")
  s.shape("without a parser: the content after it", 6, "5..7", "    }}> ... </button>")
  vim.treesitter.language.register("tsx", "typescriptreact")
  done(buf, "bare_end.tsx")

  -- A function's head by itself, in the forms a file may write one: the
  -- brace on a line of its own, an arrow with no parentheses and one with
  -- no body, type parameters that wrap, a default value that wraps, a
  -- method of an object and a property that is an arrow. A fold key between
  -- the parentheses closes the parameters alone; on the body, the body.
  local heads = file("heads.tsx", {
    "function braced(", --      1
    "  a: number,", --          2
    "  b: number,", --          3
    ")", --                     4
    "{", --                     5
    "  return a + b;", --       6
    "}", --                     7
    "const one = x => {", --    8
    "  return x;", --           9
    "};", --                   10
    "const expr = (", --       11
    "  a: number,", --         12
    ") => a + 1;", --          13
    "function generic<T,", --  14
    "  U>(", --                15
    "  a: T,", --              16
    "  b: U,", --              17
    "): void {", --            18
    "  use(a, b);", --         19
    "}", --                    20
    "function dflt(", --       21
    "  a = {", --              22
    "    x: 1,", --            23
    "  },", --                 24
    "  b = 2,", --             25
    ") {", --                  26
    "  return a;", --          27
    "}", --                    28
    "const obj = {", --        29
    "  method(", --            30
    "    e: number,", --       31
    "  ) {", --                32
    "    return e;", --        33
    "  },", --                 34
    "};", --                   35
    "class K {", --            36
    "  handle = (", --         37
    "    e: number,", --       38
    "  ) => {", --             39
    "    return e;", --        40
    "  };", --                 41
    "}", --                    42
  })
  --- The fold a key on line `l` closes, as it reads, and whether each of
  --- some other lines is in a closed fold then.
  local function key_on(l, also)
    fold(l)
    local out = { shape(l) }
    for _, other in ipairs(also or {}) do
      out[#out + 1] = other .. ":" .. vim.fn.foldclosed(other)
    end
    return out
  end
  check("a brace on a line of its own: the key between the parentheses, and on the body", {
    key_on(2, { 6 }),
    key_on(6, { 2 }),
  }, { { "1..4 function braced( ... )", "6:-1" }, { "5..7 { ... }", "2:-1" } })
  check("an arrow with one parameter and no parentheses: its body; one with no body: its parameters", {
    key_on(9),
    key_on(12),
  }, { { "8..10 const one = x => { ... };" }, { "11..13 const expr = ( ... ) => a + 1;" } })
  check("type parameters that wrap: the key on their second line and on a parameter closes the parameters", {
    key_on(15, { 16, 19 }),
    key_on(16, { 15, 19 }),
  }, { { "15..18 U>( ... ): void {", "16:15", "19:-1" }, { "15..18 U>( ... ): void {", "15:15", "19:-1" } })
  check("a default value that wraps: the key on it closes it alone; on another parameter, the parameters", {
    key_on(23, { 25, 27 }),
    key_on(25, { 23, 27 }),
  }, { { "22..24 a = { ... },", "25:-1", "27:-1" }, { "21..26 function dflt( ... ) {", "23:21", "27:-1" } })
  check("a method of an object, and a property that is an arrow: the parameters of each", {
    key_on(31, { 33 }),
    key_on(38, { 40 }),
  }, { { "30..32 method( ... ) {", "33:-1" }, { "37..39 handle = ( ... ) => {", "40:-1" } })
  done(heads, "heads.tsx")
end)
