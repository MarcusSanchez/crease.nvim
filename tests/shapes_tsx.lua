-- Fold shapes in TSX, with vtsls: an element folds through its closing
-- tag, a wrapped opening tag through its `/>` or `>`, a class through its
-- brace; each fold line shows the closer.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")
local ranges = require("crease.ranges")

require("crease").setup()
vim.lsp.enable("vtsls")
lib.suite({ server = "vtsls", dir = "tsx", file = "page.tsx", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/shapes.lua")(t)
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
    local was = vim.wo.foldtext
    vim.wo[0][0].foldtext = "v:lua.crease_test_tsx()"
    vim.fn.foldtextresult(l)
    vim.wo[0][0].foldtext = was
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
end)
