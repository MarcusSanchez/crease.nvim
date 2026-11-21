-- crease.languages: what each filetype is known by.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/lib.lua")
lib.run(function(t)
  local keywords = require("crease.languages").keywords
  local function words(set)
    local out = vim.tbl_keys(set)
    table.sort(out)
    return table.concat(out, " ")
  end
  local lua = keywords("lua")
  t.check("lua: the words that open a block", words(lua.open), "do else function repeat then")
  t.check("lua: the words that close one", words(lua.close), "end until")
  t.check("lua: the words a closing line starts with", words(lua.lead), "else elseif end until")
  local sh = keywords("sh")
  t.check("sh: the words that open a block", words(sh.open), "case do elif else then")
  t.check("sh: the words that close one", words(sh.close), "done esac fi")
  t.check("sh: the words a closing line starts with", words(sh.lead), "done elif else esac fi")
  t.check("bash is sh", keywords("bash") == sh, true)
  t.check("zsh is sh", keywords("zsh") == sh, true)
  -- the words that end a statement's head where the head wrapped before them
  local ends_head = require("crease.normalise").ends_head
  local said = {}
  for _, case in ipairs({
    { "then", "lua" },
    { "  do", "lua" },
    { "then", "sh" },
    { "do", "zsh" },
    { "done", "sh" }, -- a longer word
    { "x then", "lua" }, -- not at the start
    { "function f()", "lua" }, -- opens a block, and begins a statement of its own
    { "then", "go" }, -- no keyword blocks in the filetype
  }) do
    said[#said + 1] = tostring(ends_head(case[1], case[2]))
  end
  t.check(
    "a line that begins with the word that ends a wrapped head",
    table.concat(said, " "),
    "true true true true false false false false"
  )
  t.check("a filetype without keyword blocks has none", keywords("go"), nil)
  t.check("no filetype, no keywords", keywords(nil), nil)

  -- what treesitter adds to a server's folds, by parser
  local supplement = require("crease.languages").supplement
  local c = supplement("c")
  t.check("c: preprocessor conditionals as regions, #include runs as imports", {
    c.nodes,
    c.runs,
  }, { "[(preproc_ifdef) (preproc_if)] @e", { query = "(preproc_include) @e", kind = "imports" } })
  t.check("c: its parser, which comes with Neovim, knows both queries", {
    (pcall(vim.treesitter.query.parse, "c", c.nodes)),
    (pcall(vim.treesitter.query.parse, "c", c.runs.query)),
  }, { true, true })
  t.check("cpp is c", supplement("cpp") == c, true)
  local tsx = supplement("tsx")
  t.check("tsx: JSX elements, and no runs", { tsx.nodes:find("jsx_element", 1, true) ~= nil, tsx.runs }, { true })
  t.check("javascript is tsx", supplement("javascript") == tsx, true)
  t.check("gleam: its bracketed regions", supplement("gleam").nodes:find("(function_parameters)", 1, true) ~= nil, true)
  t.check("a parser with nothing to add", { supplement("go"), supplement("lua") }, {})
  t.check("no parser, nothing to add", supplement(nil), nil)

  -- a fold line of a language's own
  local own = require("crease.languages").line
  t.check("go has a fold line of its own for some folds; lua and no filetype have none", {
    type(own("go")),
    own("lua"),
    own(nil),
  }, { "function" })
end)
