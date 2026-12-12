-- What setup() does to Vim's fold options, and the fold expression where
-- no language server folds: treesitter's levels, else indentation, as the
-- `sources` option allows; and an error inside it kept instead of lost.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
lib.run(function(t)
  local crease = require("crease")
  local folds = require("crease.window.folds")
  local guard = require("crease.guard")
  local ours = require("crease.window.options").foldexpr
  local check = t.check
  --- How a window folds, and how a buffer opened in it later would: the
  --- fold options are local to a window, which holds both values.
  local function folding(win)
    return vim.api.nvim_win_call(win or 0, function()
      return {
        now = { vim.wo.foldmethod, vim.wo.foldexpr, vim.wo.foldlevel },
        later = { vim.go.foldmethod, vim.go.foldexpr, vim.go.foldlevel },
      }
    end)
  end
  local vims, plugins = { "manual", "0", 0 }, { "expr", ours, 99 }

  -- the options ------------------------------------------------------------------

  -- Nothing is set in advance: what a window starts a buffer with stays
  -- Vim's, or the user's. A window is taken when a file is shown in it.
  check("Vim's defaults, to begin with", folding(), { now = vims, later = vims })
  crease.setup({ options = false })
  check("options = false: nothing is touched", folding(), { now = vims, later = vims })
  crease.setup({ options = { foldexpr = false } })
  check("foldexpr = false: nothing is touched either", folding(), { now = vims, later = vims })
  crease.setup({ options = { foldlevel = false } })
  check("foldlevel = false: the window is taken, its folds as Vim has them", folding(), {
    now = { "expr", ours, 0 },
    later = vims,
  })
  vim.cmd("setlocal foldmethod=manual foldexpr=0")

  -- four windows before setup(): one as Vim made it, and three set apart
  -- by a `:setlocal`, by diff mode, and by a fold level of their own
  local plain = vim.api.nvim_get_current_win()
  vim.cmd("new")
  local marker = vim.api.nvim_get_current_win()
  vim.cmd("setlocal foldmethod=marker")
  vim.cmd("new")
  local diff = vim.api.nvim_get_current_win()
  vim.cmd("setlocal foldmethod=manual")
  vim.cmd("diffthis")
  vim.cmd("new")
  local level = vim.api.nvim_get_current_win()
  vim.cmd("setlocal nodiff foldmethod=manual foldlevel=2")
  local function method_and_level(win)
    local now = folding(win).now
    return { now[1], now[3] }
  end
  check("the four windows as they stand", {
    method_and_level(plain),
    method_and_level(marker),
    method_and_level(diff)[1],
    method_and_level(level),
  }, { { "manual", 0 }, { "marker", 0 }, "diff", { "manual", 2 } })
  crease.setup()
  check("a window that folded Vim's way folds the plugin's, its folds open", folding(plain).now, plugins)
  check(
    "a window with a fold method of its own keeps it, and its fold level",
    method_and_level(marker),
    { "marker", 0 }
  )
  check("a window in diff mode keeps it", folding(diff).now[1], "diff")
  check("a window with a fold level of its own is taken, and keeps the level", folding(level).now, { "expr", ours, 2 })
  check("what windows start a buffer with is nobody's but the user's", {
    folding(plain).later,
    folding(marker).later,
    folding(level).later,
  }, { vims, vims, vims })
  vim.api.nvim_set_current_win(plain)
  vim.cmd("new")
  check("a window split from one that was taken folds the plugin's way", folding().now, plugins)
  vim.cmd("only")
  vim.cmd("enew")
  check("so does another buffer in the same window", folding().now, plugins)
  vim.cmd("tabnew")
  check("and a new tab page", folding().now, plugins)
  vim.cmd("tabclose")
  vim.cmd("normal! zM")
  vim.cmd("doautocmd BufWinEnter")
  check("a window already taken is left as it is: its fold level may be a `zM`", folding().now, { "expr", ours, 0 })
  crease.setup()
  check("setup() again changes nothing there", folding().now, { "expr", ours, 0 })

  -- a fold level the user set everywhere is theirs
  vim.cmd("set foldlevel=3")
  vim.cmd("enew")
  check("a fold level set everywhere is left alone when a window is taken", folding().now, { "expr", ours, 3 })
  vim.cmd("set foldlevel=0")

  -- someone's own way of folding everywhere, and another in one window:
  -- the first is what the plugin replaces, the second is that window's own
  vim.cmd("set foldmethod=indent")
  vim.cmd("enew")
  check("a fold method set everywhere gives way to the plugin's", folding().now, plugins)
  vim.cmd("set foldmethod=expr foldexpr=Mine()")
  vim.cmd("enew")
  check("so does a fold expression set everywhere", folding().now, plugins)
  vim.cmd("new")
  vim.cmd("setlocal foldexpr=Other()")
  vim.cmd("doautocmd BufWinEnter")
  check("one set in a single window stays", folding().now, { "expr", "Other()", 99 })
  vim.cmd("only")
  vim.cmd("set foldmethod=manual foldexpr=0")
  vim.cmd("enew")

  -- indentation ----------------------------------------------------------------------

  local function fill(lines, filetype)
    vim.cmd("enew!")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.bo.shiftwidth = 2
    vim.bo.filetype = filetype or ""
    vim.cmd("normal! zX")
    vim.cmd("normal! zR")
  end
  local function levels()
    local out = {}
    for line = 1, vim.api.nvim_buf_line_count(0) do
      out[line] = crease.foldexpr(line)
    end
    return table.concat(out, " ")
  end
  local function closes(start, stop) -- from everything open
    vim.cmd("normal! zR")
    return folds.close_exact(start, stop)
  end
  local text = { "a", "  b", "  c", "    d", "", "    e", "  f", "g" }
  fill(text)
  check(
    "a file with no parser folds by its indentation; a blank line takes its neighbours'",
    levels(),
    "0 1 1 2 -1 2 1 0"
  )
  check("and Vim builds those folds", { closes(2, 7), closes(4, 6), closes(2, 3) }, { true, true, false })
  -- tabs count by 'tabstop', and 'shiftwidth' 0 means that too
  fill({ "a", "\tb", "\t\tc", "    d", "e" })
  vim.bo.tabstop, vim.bo.shiftwidth = 4, 0
  check("tabs, and a shiftwidth of 0", levels(), "0 1 2 1 0")
  vim.bo.shiftwidth = 8
  check("a wider shiftwidth makes fewer levels of the same text", levels(), "0 0 1 0 0")

  -- treesitter -----------------------------------------------------------------------

  local lua = { "local function f(a)", "  if a then", "    return 1", "  end", "  return 2", "end", "", "local x = 1" }
  fill(lua, "lua")
  check("Neovim's own filetype plugin for Lua sets a fold expression; ours is put back", vim.wo.foldexpr, ours)
  check("a file with a parser and a folds query folds by treesitter", { closes(1, 6), closes(2, 4) }, { true, true })
  vim.cmd("normal! zR")
  check("the function's first line is where treesitter starts a fold", crease.foldexpr(1), ">1")
  vim.bo.filetype = "text"
  vim.cmd("normal! zX")
  check("the same lines under another filetype fold by indentation again", levels(), "0 1 2 1 1 0 -1 0")

  -- a parser alone is not enough: Neovim has one for help files and no folds
  -- query to go with it
  fill(text, "help")
  check("a file with a parser and no folds query folds by its indentation", {
    vim.treesitter.language.add("vimdoc"),
    vim.treesitter.query.get("vimdoc", "folds"),
    levels(),
  }, { true, nil, "0 1 1 2 -1 2 1 0" })

  -- the sources option ----------------------------------------------------------------

  crease.setup({ sources = { treesitter = false } })
  fill(lua, "lua")
  check("treesitter = false: a Lua file folds by its indentation", levels(), "0 1 2 1 1 0 -1 0")
  crease.setup({ sources = { treesitter = false, indent = false } })
  fill(lua, "lua")
  check("indent = false as well: nothing folds", levels(), "0 0 0 0 0 0 0 0")
  crease.setup({ sources = { indent = false } })
  fill(text)
  check("indent = false: a file with no parser does not fold", levels(), "0 0 0 0 0 0 0 0")
  fill(lua, "lua")
  check("while a file with one still does", { closes(1, 6), closes(2, 4) }, { true, true })
  crease.setup()

  -- an error inside the fold expression ------------------------------------------------

  -- Neovim swallows it: no message, nothing in v:errmsg, no folds. The
  -- plugin keeps the first one and says so once.
  local said, notify, treesitter_foldexpr = {}, vim.notify, vim.treesitter.foldexpr
  vim.notify = function(message, how)
    said[#said + 1] = { message, how }
  end
  vim.treesitter.foldexpr = function()
    error("treesitter fell over")
  end
  fill(lua, "lua")
  check("an error inside it gives every line level 0", levels(), "0 0 0 0 0 0 0 0")
  check("nothing is said in the middle of folding, where a message cannot be shown", #said, 0)
  t.wait(20)
  check("it is said once, however many lines failed", #said, 1)
  check("as an error that names the fold expression and the cause", {
    said[1][1]:find("crease: the fold expression failed", 1, true) ~= nil,
    said[1][1]:find("treesitter fell over", 1, true) ~= nil,
    said[1][2],
  }, { true, true, vim.log.levels.ERROR })
  check(
    "and kept, with where it happened",
    guard.errors["the fold expression"]:find("stack traceback", 1, true) ~= nil,
    true
  )
  vim.cmd("silent checkhealth crease")
  -- (a later Neovim writes the report after the command has returned)
  vim.wait(2000, function()
    return vim.api.nvim_buf_line_count(0) > 1
  end, 5)
  local health = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  check(":checkhealth shows it, and how often it happened", {
    health:find("the fold expression failed", 1, true) ~= nil,
    health:find("treesitter fell over", 1, true) ~= nil,
    guard.counts["the fold expression"] > 1,
    health:find(guard.counts["the fold expression"] .. " times", 1, true) ~= nil,
  }, { true, true, true, true })
  vim.cmd("bwipeout!")

  -- anything can be raised, not only a string
  guard.errors, guard.counts, said = {}, {}, {}
  vim.treesitter.foldexpr = function()
    error({ code = 7 })
  end
  fill(lua, "lua")
  check("an error that is not a string gives level 0 too", levels(), "0 0 0 0 0 0 0 0")
  t.wait(20)
  check("and is said and kept like any other", {
    #said,
    said[1] and said[1][1]:find("code = 7", 1, true) ~= nil,
    guard.errors["the fold expression"]:find("code = 7", 1, true) ~= nil,
  }, { 1, true, true })
  vim.cmd("silent checkhealth crease")
  -- (a later Neovim writes the report after the command has returned)
  vim.wait(2000, function()
    return vim.api.nvim_buf_line_count(0) > 1
  end, 5)
  health = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  check(":checkhealth can show that one as well", health:find("code = 7", 1, true) ~= nil, true)
  vim.cmd("bwipeout!")
  -- an error that says what it is
  guard.errors, guard.counts, said = {}, {}, {}
  vim.treesitter.foldexpr = function()
    error(setmetatable({}, {
      __tostring = function()
        return "an error with a word for itself"
      end,
    }))
  end
  fill(lua, "lua")
  check("an error that is an object with its own text gives level 0 as well", levels(), "0 0 0 0 0 0 0 0")
  t.wait(20)
  check(
    "and is said in its own words",
    said[1] and said[1][1]:find("an error with a word for itself", 1, true) ~= nil,
    true
  )
  check("the place it was raised is kept for the first failure only: the rest are counted", {
    guard.errors["the fold expression"]:find("stack traceback", 1, true) ~= nil,
    guard.counts["the fold expression"] > 1,
  }, { true, true })
  vim.cmd("bwipeout!")
  vim.treesitter.foldexpr, vim.notify = treesitter_foldexpr, notify
  fill(lua, "lua")
  check("the fold expression works again once the cause is gone", crease.foldexpr(1), ">1")

  -- What Neovim calls at an event goes through the guard by a wrapper of
  -- it: what the function returns is handed back (an autocommand that
  -- returns true is deleted, a buffer's listener let go), and what it
  -- raises is kept and said once, with nothing handed back.
  do
    local handed = guard.wrap
      and guard.wrap("a wrapped handler, tried", function(a, b)
        if a == "raise" then
          error("staged")
        end
        return a and b
      end)
    local said = {}
    vim.notify = function(msg)
      said[#said + 1] = msg
    end
    local wrapped = handed and { handed(true, true), handed(true, false), handed("raise"), handed("raise") } or {}
    vim.wait(20, function()
      return false
    end)
    vim.notify = notify
    check(
      "a handler through the guard: what it returns is handed back; what it raises is kept, counted and said once",
      {
        wrapped[1],
        wrapped[2],
        wrapped[3] == nil and wrapped[4] == nil,
        guard.counts["a wrapped handler, tried"],
        (guard.errors["a wrapped handler, tried"] or ""):find("staged", 1, true) ~= nil,
        #said,
      },
      { true, false, true, 2, true, 1 }
    )
    guard.errors["a wrapped handler, tried"], guard.counts["a wrapped handler, tried"] = nil, nil
  end
  -- (a buffer's listener goes through it too: an error as the text
  -- changes is kept, and the listener is there for the next change)
  do
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "one two" })
    local st = require("crease.ranges.listen").kept(buf)
    local get_text, told = vim.api.nvim_buf_get_text, vim.notify
    vim.notify = function() end
    vim.api.nvim_buf_get_text = function()
      error("staged, as the text changes")
    end
    local changed = {
      pcall(vim.api.nvim_buf_set_text, buf, 0, 4, 0, 4, { "x" }),
      (pcall(vim.api.nvim_buf_set_text, buf, 0, 4, 0, 4, { "y" })),
    }
    vim.api.nvim_buf_get_text = get_text
    vim.wait(20, function()
      return false
    end)
    vim.notify = told
    check("an error in a buffer's listener as the text changes: kept under its name, the listener there still", {
      changed,
      (guard.errors["an edit's folds moved"] or ""):find("staged", 1, true) ~= nil,
      guard.counts["an edit's folds moved"],
      st.edits,
    }, { { true, true }, true, 2, 2 })
    guard.errors["an edit's folds moved"], guard.counts["an edit's folds moved"] = nil, nil
    vim.api.nvim_buf_delete(buf, { force = true })
  end
  -- (and what a key runs: an error in it is kept and said as any other,
  -- and the key fails as a key of Vim's fails, each time. What a function
  -- of the user's own raises inside it is theirs: kept under no name, and
  -- raised to them as it was)
  do
    local fail, told, failed = guard.fail, vim.notify, 0
    vim.notify = function() end
    guard.fail = function()
      failed = failed + 1
    end
    local keyed = guard.key
        and {
          pcall(guard.key, "a key, tried", function(a)
            return a
          end, 1),
          pcall(guard.key, "a key, tried", error, "staged, in a key"),
          pcall(guard.key, "a key, tried", error, "staged, in a key"),
          pcall(
            guard.key,
            "a key, tried",
            guard.theirs(function()
              error("the user's own")
            end)
          ),
        }
      or {}
    guard.fail = fail
    vim.wait(20, function()
      return false
    end)
    vim.notify = told
    check(
      "what a key runs through the guard: kept and counted, the key failed each time; the user's own raised as it was",
      {
        keyed[1],
        keyed[2],
        keyed[3],
        keyed[4],
        tostring(keyed[5]):find("the user's own", 1, true) ~= nil,
        failed,
        guard.counts["a key, tried"],
        (guard.errors["a key, tried"] or ""):find("staged, in a key", 1, true) ~= nil,
      },
      { true, true, true, false, true, 2, 2, true }
    )
    guard.errors["a key, tried"], guard.counts["a key, tried"] = nil, nil
  end
  -- (and a function that is somebody else's, called inside what runs
  -- under the guard: what it returns is handed back; what it raises is
  -- raised again as it was, a string or no string, and kept under no name)
  do
    local raised = {}
    local theirs = guard.theirs(function(a, b)
      if a == "raise" then
        error(b, 0)
      end
      return a, b
    end)
    local function inside(...)
      return (select("#", theirs(...)))
    end
    local got = {
      guard.try("another's function, tried", inside, 1, 2),
      select(2, guard.try("another's function, tried", inside, 1, 2)),
      select(2, pcall(guard.try, "another's function, tried", inside, "raise", "a string of theirs")),
      select(2, pcall(guard.try, "another's function, tried", inside, "raise", raised)) == raised,
      guard.errors["another's function, tried"] == nil,
    }
    check("another's function inside the guard: handed back what it returns; what it raises raised as it was", got, {
      true,
      2,
      "a string of theirs",
      true,
      true,
    })
  end

  -- The plugin's expression written another way that Vim takes for the
  -- same call (the module's name in brackets, in either quote marks; the
  -- line's number said outright; blanks inside the brackets) is the plugin's
  -- own: such a window is the plugin's in full, and is given its fold
  -- line. What merely calls it is not, nor what Vim does not take.
  local theirs = require("crease.window.options")
  --- Whether a window given that expression is the plugin's, whether it
  --- has the plugin's fold line, and the fold level of an indented line.
  local function written(expr)
    vim.cmd("enew!")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "a", "  b", "  c", "d" })
    vim.bo.shiftwidth = 2
    vim.wo[0][0].foldmethod, vim.wo[0][0].foldexpr = "expr", expr
    vim.cmd("normal! zx")
    return { theirs.ours(), vim.wo.foldtext == theirs.foldtext, vim.fn.foldlevel(2) }
  end
  check(
    "the plugin's expression written another way that is the same call: the plugin's own window, with its fold line",
    {
      written("v:lua.require('crease').foldexpr()"),
      written([[v:lua.require("crease").foldexpr()]]),
      written("v:lua.require'crease'.foldexpr(v:lnum)"),
      written("v:lua.require( 'crease' ).foldexpr( v:lnum )"),
    },
    { { true, true, 1 }, { true, true, 1 }, { true, true, 1 }, { true, true, 1 } }
  )
  check("an expression that calls it some other way: not the plugin's own", {
    written([[luaeval("require('crease').foldexpr()")]]),
    written("v:lua.require'crease.ranges'.foldexpr()"),
  }, { { false, false, 1 }, { false, false, 1 } })
  check(
    "nor one that Vim does not take for that call: a blank outside the brackets, quote marks that differ, another line",
    {
      written([[v:lua.require"crease".foldexpr()]]),
      written("v:lua.require'crease'.fold expr()"),
      written("v:lua.require'crease'.foldexpr ()"),
      written("v:lua.require ('crease').foldexpr()"),
      written([[v:lua.require('crease").foldexpr()]]),
      written("v:lua.require('crease').foldexpr(1)"),
    },
    {
      { false, false, 0 },
      { false, false, 0 },
      { false, false, 0 },
      { false, false, 0 },
      { false, false, 0 },
      { false, false, 0 },
    }
  )
  --- The same for the fold line, in a window of the plugin's: whether it
  --- draws the plugin's way, and whether the caret is at work there.
  local function drawn(text)
    written(ours)
    vim.wo[0][0].foldtext = text
    return { theirs.draws(), require("crease.caret").active(vim.api.nvim_get_current_win()) }
  end
  check("the fold line written so: drawn the plugin's way, the caret at work; called some other way, not", {
    drawn("v:lua.require('crease').foldtext()"),
    drawn([[v:lua.require("crease").foldtext()]]),
    drawn("v:lua.require'crease'.foldtext( )"),
    drawn([[luaeval("require('crease').foldtext()")]]),
  }, { { true, true }, { true, true }, { true, true }, { false, false } })
  --- What such a window has for a fold line once `after` has been done:
  --- the line written so, the expression the plugin's own.
  local function line_after(after)
    written(ours)
    vim.wo[0][0].foldtext = "v:lua.require('crease').foldtext()"
    vim.wo[0][0].foldexpr = ours -- (said again: the fold line there is seen)
    after()
    return vim.wo.foldtext
  end
  check("the fold line written so goes with the folds as the plugin's own: given back when they are no more its own", {
    line_after(function()
      vim.wo[0][0].foldmethod = "manual"
    end),
    line_after(function()
      crease.setup({ options = { foldtext = false } })
    end),
  }, { "foldtext()", "foldtext()" })
  crease.setup()

  -- Vim does not work the folds of an expression out again when Insert
  -- mode is left (its own indent method does): a line whose level was
  -- taken while it was blank would keep it. The plugin has them worked out
  -- for the lines that were typed in.
  vim.cmd("bwipeout!")
  vim.fn.writefile({ "a", "\tbcd", "\tefg", "z" }, "stale.txt")
  vim.cmd.edit("stale.txt")
  vim.cmd("normal! zR")
  vim.api.nvim_win_set_cursor(0, { 2, 2 })
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("ciwZ<Esc>", true, false, true), "x", false)
  check("a word replaced in Insert mode on an indented line: its level is right when Insert mode is left", {
    vim.fn.getline(2),
    { vim.fn.foldlevel(2), vim.fn.foldlevel(3) },
  }, { "\tZ", { 1, 1 } })
  vim.cmd("3foldclose")
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("o\tnew<Esc>", true, false, true), "x", false)
  -- (as with Vim's own indent method: the level is right, and the fold
  -- is open after typing beside it)
  check("a line opened above a closed fold by indentation joins it, as Vim's own indent method has it", {
    vim.fn.getline(2),
    vim.fn.foldlevel(2),
    { vim.fn.foldclosed(3), vim.fn.foldclosedend(3) },
  }, { "\tnew", 1, { -1, -1 } })
  vim.cmd("bwipeout!")

  -- Typed, against Vim's own indent method in a Neovim without the
  -- plugin: lines typed in while a fold elsewhere is closed. (Vim makes a
  -- fold that appears then a closed one; what was typed is left open, and
  -- the cursor where it was.)
  local function typed_into(init, keys)
    local child = lib.child({
      init = "vim.o.shiftwidth = 4\n" .. init .. [[

        vim.fn.writefile({ "a", "    a1", "    a2", "b", "c", "    c1", "    c2", "d" }, "typed.txt")
        vim.cmd.edit("typed.txt")
        vim.cmd("normal! zR")
      ]],
      cwd = vim.fn.tempname():match("^(.*)/[^/]*$"),
    })
    for _, key in ipairs(keys) do
      child.typed(key)
    end
    local left = child.lua([[
      local out = {}
      for line = 1, vim.fn.line("$") do
        out[#out + 1] = line .. ":" .. vim.fn.foldlevel(line) .. (vim.fn.foldclosed(line) ~= -1 and "c" or "")
      end
      return table.concat(out, " ") .. ", the cursor on " .. vim.fn.line(".")
    ]])
    child.stop()
    return left
  end
  local typing = {
    { "2Gzc", "4G", "o", "    x<CR>    y", "<Esc>" }, -- a block below a closed fold
    { "6Gzc", "4G", "o", "    x<CR>    y", "<Esc>" }, -- above one
    { "2Gzc", "6Gzc", "4G", "o", "    x<CR>y<CR>    z<CR>    w", "<Esc>" }, -- two blocks, between two
    { "2Gzc", "8G", "A", "<CR>    x<CR>    y", "<Esc>", ":silent undo<CR>" }, -- and taken back
    { "4G", "o", "    x<CR>    y", "<Esc>" }, -- with nothing closed
  }
  local with, without = {}, {}
  for index, keys in ipairs(typing) do
    with[index] = typed_into([[require("crease").setup()]], keys)
    without[index] = typed_into("vim.o.foldmethod = 'indent' vim.o.foldlevel = 99", keys)
  end
  check(
    "typed: lines typed in while another fold is closed are folded and left open, as Vim's indent method has it",
    with,
    without
  )

  -- A file treesitter folds, with nothing there that reads its tree again
  -- when the text changes (no highlighting by treesitter: C, on a Neovim
  -- with nothing added). Neovim brings its fold levels up to date when
  -- the tree is read again, and for a change inside one line nothing
  -- else has it read. A character taken from the word that makes a
  -- region one, and given back: the levels follow the text both times.
  local tree = lib.child({ init = [[require("crease").setup({ persist = { enabled = false } })]] })
  tree.lua([[
    vim.fn.writefile({ "enum {", "  a,", "  b,", "};", "", "int f(void) {", "  return 1;", "}" }, "levels.c")
    vim.cmd.edit("levels.c")
    function Levels()
      vim.wait(300, function()
        return false
      end)
      local out = {}
      for line = 1, 4 do
        out[#out + 1] = vim.fn.foldlevel(line)
      end
      return table.concat(out, " ") .. (vim.fn.foldclosed(2) ~= -1 and ", closed" or ", open")
    end
  ]])
  local at_first = {
    tree.lua("return require('crease.ranges.expr').source(0)"),
    tree.lua("return vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()] == nil"),
    tree.lua("return Levels()"),
  }
  local followed = {}
  -- (in Normal mode on an open line; on the closed fold's own line; and
  -- typed in Insert mode, which is seen to when Insert mode is left)
  local steps =
    { "1G0x", ":silent undo<CR>", "2Gzc", "x", ":silent undo<CR>", "2Gzc", "zo", "1GI//<Esc>", ":silent undo<CR>" }
  for _, keys in ipairs(steps) do
    tree.typed(keys)
    followed[#followed + 1] = keys .. ": " .. tree.lua("return Levels()")
  end
  tree.stop()
  check("a file treesitter folds, nothing else reading its tree: it is folded by the tree", at_first, {
    "treesitter",
    true,
    "1 1 1 1, open",
  })
  check("typed there: a change inside a line, and its undoing: the fold levels follow the text each time", followed, {
    "1G0x: 0 0 0 0, open",
    ":silent undo<CR>: 1 1 1 1, open",
    "2Gzc: 1 1 1 1, closed",
    "x: 0 0 0 0, open",
    ":silent undo<CR>: 1 1 1 1, open",
    "2Gzc: 1 1 1 1, closed",
    "zo: 1 1 1 1, open",
    "1GI//<Esc>: 0 0 0 0, open",
    ":silent undo<CR>: 1 1 1 1, open",
  })
end)
