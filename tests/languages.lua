-- crease.languages: what each filetype is known by.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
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
  local ends_head = require("crease.ranges.normalise").ends_head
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
  -- (its first answer: the second says whether a filetype has them switched off)
  local function supplement(parser, filetype)
    return (require("crease.languages").supplement(parser, filetype))
  end
  local function off(parser, filetype)
    return (select(2, require("crease.languages").supplement(parser, filetype)))
  end
  local c = supplement("c")
  t.check("c: preprocessor conditionals as regions, #include runs as imports", {
    c.nodes,
    c.runs,
  }, { "[(preproc_ifdef) (preproc_if) (case_statement)] @e", { query = "(preproc_include) @e", kind = "imports" } })
  t.check("c: its parser, which comes with Neovim, knows both queries", {
    (pcall(vim.treesitter.query.parse, "c", c.nodes)),
    (pcall(vim.treesitter.query.parse, "c", c.runs.query)),
  }, { true, true })
  local cpp = supplement("cpp")
  t.check("cpp is c, with the sections of a class", {
    cpp.nodes == c.nodes,
    cpp.runs == c.runs,
    cpp.sections,
    c.sections,
    (pcall(vim.treesitter.query.parse, "c", c.nodes)),
  }, { true, true, "(field_declaration_list (access_specifier) @e)", nil, true })
  local tsx = supplement("tsx")
  t.check("tsx: JSX elements, and no runs", { tsx.nodes:find("jsx_element", 1, true) ~= nil, tsx.runs }, { true })
  -- (a function's parameters and its body in all three; a return type
  -- where there are types: the javascript parser has no name for one)
  local function has(parser, what)
    return supplement(parser).nodes:find(what, 1, true) ~= nil
  end
  t.check("javascript: the elements and a function's head, and no return type", {
    has("javascript", "jsx_element"),
    has("javascript", "(formal_parameters) @e"),
    has("javascript", "body: (statement_block) @e"),
    has("javascript", "return_type"),
  }, { true, true, true, false })
  t.check("tsx: a function's head, its return type too", {
    has("tsx", "(formal_parameters) @e"),
    has("tsx", "body: (statement_block) @e"),
    has("tsx", "return_type: (_) @e"),
  }, { true, true, true })
  t.check("typescript: a function's head and its return type, and no elements", {
    has("typescript", "(formal_parameters) @e"),
    has("typescript", "body: (statement_block) @e"),
    has("typescript", "return_type: (_) @e"),
    has("typescript", "jsx_element"),
  }, { true, true, true, false })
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

  -- a language of the user's: the same tables, given to setup() by filetype
  local crease = require("crease")
  local normalise = require("crease.ranges.normalise")
  local helpers = dofile(here .. "/helpers/line_helpers.lua")(t)
  local fish = {
    keywords = {
      open = { "function", "if", "for", "while", "switch", "begin" },
      close = { "end" },
      lead = { "end", "else", "case" },
    },
  }
  crease.setup({ languages = { fish = fish } })
  local given = keywords("fish")
  t.check("a language setup() was given: its words, as sets", {
    words(given.open),
    words(given.close),
    words(given.lead),
    words(given.head),
  }, { "begin for function if switch while", "end", "case else end", "" })
  t.check("it has no words that end a wrapped head: no line does, and asking is no error", {
    pcall(ends_head, "then", "fish"),
  }, { true, false })
  local function spans(rows, lines, filetype)
    local list, out = {}, {}
    for _, r in ipairs(rows) do
      list[#list + 1] = { startLine = r[1], endLine = r[2] }
    end
    for _, r in ipairs(normalise.normalise(list, lines, filetype)) do
      out[#out + 1] = (r.s + 1) .. ".." .. (r.e + 1)
    end
    return table.concat(out, " ")
  end
  local block = { "function f", "  echo a", "end", "echo b" }
  t.check("a range that stops short of its closing word grows onto it, in that filetype", {
    spans({ { 0, 1 } }, block, "fish"),
    spans({ { 0, 1 } }, block, "text"),
  }, { "1..3", "1..2" })
  helpers.file("fish", { "function f", "  echo a", "end", "if a", "  x", "else", "  y", "end" })
  t.check("the fold line closes a block on its closing word, and goes on through a branch", {
    vim.bo.filetype,
    helpers.reads(1, 3),
    helpers.reads(4, 8),
  }, { "fish", "function f ... end", "if a ... else ... end" })
  crease.setup({ languages = { fish = { keywords = { open = { "if" }, close = { "end" } } } } })
  t.check(
    "the words a closing line starts with are those that close a block, where none are given",
    words(keywords("fish").lead),
    "end"
  )
  t.check("the built-in languages are there beside it", { keywords("lua") == lua, keywords("bash") == sh }, {
    true,
    true,
  })
  -- (how the help file gives Lua, as an example of a language)
  crease.setup({
    languages = {
      lua = {
        keywords = {
          open = { "function", "then", "do", "repeat", "else" },
          close = { "end", "until" },
          lead = { "end", "until", "else", "elseif" },
          head = { "then", "do" },
        },
      },
      c = {
        treesitter = {
          nodes = "[(preproc_ifdef) (preproc_if) (case_statement)] @e",
          runs = { query = "(preproc_include) @e", kind = "imports" },
        },
      },
    },
  })
  t.check("Lua and C given as the help file gives them are Lua and C as they are built in", {
    keywords("lua") ~= lua,
    keywords("lua"),
    supplement("c", "c") ~= c,
    supplement("c", "c"),
  }, { true, lua, true, c })
  crease.setup({
    languages = { lua = { keywords = { open = { "function" }, close = { "end" } } }, sh = { keywords = false } },
  })
  t.check("a built-in language's words given anew, and another's switched off: that filetype's alone", {
    words(keywords("lua").open),
    keywords("sh") == nil,
    normalise.keyword_blocks("sh"),
    keywords("bash") == sh,
  }, { "function", true, false, true })
  crease.setup()
  t.check("setup() again without them: the built-in languages as they were", {
    keywords("lua") == lua,
    keywords("sh") == sh,
    keywords("fish") == nil,
  }, { true, true, true })
  t.check("a filetype of several parts is known by the first of them that is known", {
    keywords("lua.luau") == lua,
    keywords("x.zsh") == sh,
    keywords("x.y") == nil,
    type(own("x.go")),
  }, { true, true, true, "function" })
  crease.setup({ languages = { luau = { keywords = { close = { "end" } } } } })
  t.check("and by what the user gave before what is built in", words(keywords("lua.luau").close), "end")
  -- what treesitter adds, by filetype where it is the user's
  crease.setup({
    languages = {
      c = { treesitter = { nodes = "(compound_statement) @e" } },
      cpp = { treesitter = false },
      vim = { treesitter = { runs = { query = "(comment) @e", kind = "comment" } } },
    },
  })
  t.check("what treesitter adds, given anew, switched off, and given where nothing is built in", {
    supplement("c", "c").nodes,
    supplement("c", "c").runs == nil,
    supplement("cpp", "cpp") == nil,
    supplement("vim", "vim").runs,
    supplement("tsx", "typescriptreact") == tsx,
    supplement("c") == c,
  }, { "(compound_statement) @e", true, true, { query = "(comment) @e", kind = "comment" }, true, true })
  t.check("switched off is told from none: for the comment runs every language has", {
    off("cpp", "cpp"),
    off("c", "c"),
    off("go", "go"),
    off("cpp"),
  }, { true, false, false, false })
  crease.setup()
  t.check(
    "setup() again without them: what is built in",
    { supplement("c", "c") == c, supplement("vim", "vim") == nil },
    {
      true,
      true,
    }
  )

  -- (a keyword is a name: it may hold an underscore or a digit)
  crease.setup({ languages = { basic = { keywords = { open = { "begin_block" }, close = { "end_block2" } } } } })
  t.check("a keyword of the user's that holds an underscore and a digit is found as a whole name", {
    spans({ { 0, 1 } }, { "begin_block", "  x = end_block", "end_block2", "y" }, "basic"),
    normalise.closing_keyword("end_block2", "basic"),
    normalise.closing_keyword("end_block", "basic") == nil,
  }, { "1..3", "end_block2", true })
  crease.setup()
  -- what is no code in a language: what begins a comment, and the quote
  -- marks a string stands between
  local syntax = require("crease.languages").syntax
  local function said(filetype)
    local s = syntax(filetype)
    return table.concat(s.comment, " ") .. " | " .. table.concat(s.strings, " ")
  end
  local lua_syntax = syntax("lua")
  t.check("comments and strings by filetype, and as C has them where nothing is said", {
    said("lua"),
    said("sh"),
    said("zsh"),
    said("python"),
    said("yaml"),
    said("toml"),
    said("nix"),
    said("typescript"),
    said("javascriptreact"),
    said("go"),
    said("markdown"),
    said(nil),
  }, {
    "-- | \" '",
    "# | \" '",
    "# | \" '",
    "# | \" '",
    "# | \" '",
    "# | \" '",
    '# | "',
    "// | \" ' `",
    "// | \" ' `",
    '// | " `',
    " | `",
    '// | " `',
  })
  local commented = { "function f", "  echo a # end", "end", "echo b" }
  crease.setup({ languages = { fish = { keywords = fish.keywords } } })
  local before = spans({ { 0, 1 } }, commented, "fish")
  crease.setup({
    languages = {
      fish = { keywords = fish.keywords, comment = { "#" }, strings = { '"', "'" } },
      lua = { comment = { "--", "#" } },
      nix = { strings = { '"', "'" } },
    },
  })
  t.check("given to setup(): both for a new language, one of the two for a built-in one", {
    said("fish"),
    said("lua"),
    said("nix"),
  }, { "# | \" '", "-- # | \" '", "# | \" '" })
  t.check("a closing word in a comment of the user's language is counted until its comments are said", {
    before,
    spans({ { 0, 1 } }, commented, "fish"),
  }, { "1..2", "1..3" })
  t.check(
    "a built-in language given comment leaders keeps what else it has: Lua's long brackets",
    spans({ { 0, 3 } }, { "function f()", "  --[[ a note", "  that goes on ]]", "  return 1", "end" }, "lua"),
    "1..5"
  )
  crease.setup({ languages = { lua = { comment = { "--" }, strings = { '"', "'" } } } })
  t.check("Lua's comments and strings given as the help file gives them are as built in", {
    syntax("lua") ~= lua_syntax,
    syntax("lua"),
  }, { true, lua_syntax })
  crease.setup()
  t.check("setup() again without them: as built in", { syntax("lua") == lua_syntax, said("fish") }, {
    true,
    '// | " `',
  })
  -- a real language given by the user, on a Neovim as it comes: Vim script
  -- is folded by treesitter (its parser comes with Neovim), and nothing is
  -- built in of its words
  local s = dofile(here .. "/helpers/shapes.lua")(t)
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h")
  local script = {
    "function! Greet(name) abort", -- 1
    "  if a:name ==# ''", -- 2
    "    echo 'hello'", -- 3
    "  else", -- 4
    "    echo 'hello ' . a:name", -- 5
    "  endif", -- 6
    "endfunction", -- 7
  }
  local function shown(name, opts)
    crease.setup(opts)
    vim.fn.writefile(script, dir .. "/" .. name)
    vim.cmd.edit(dir .. "/" .. name)
    return vim.wait(5000, function()
      return vim.fn.foldlevel(3) == 2
    end, 10)
  end
  t.check("a Vim script file is folded by treesitter on a Neovim as it comes", {
    shown("plain.vim"),
    vim.bo.filetype,
    require("crease.ranges").has(0),
  }, { true, "vim", false })
  s.shape("Vim script, nothing known of its words: a function", 1, "1..7", "function! Greet(name) abort ...")
  s.shape("Vim script, nothing known of its words: an if", 3, "2..6", "  if a:name ==# '' ...")
  local closing = { "endfunction", "endif", "endfor", "endwhile", "endtry" }
  local vimscript = {
    keywords = {
      open = { "function", "if", "for", "while", "try" },
      close = closing,
      lead = vim.list_extend({ "else", "elseif", "catch", "finally" }, closing),
    },
  }
  t.check("and with its words given", shown("words.vim", { languages = { vim = vimscript } }), true)
  s.shape("Vim script, its words given: a function", 1, "1..7", "function! Greet(name) abort ... endfunction")
  s.shape("Vim script, its words given: an if", 3, "2..6", "  if a:name ==# '' ... else ... endif")
  vim.cmd("normal! zR")
  crease.setup()
  t.check("every fold line read through the helpers here stood for what is in the buffer", helpers.unsound, {})
end)
