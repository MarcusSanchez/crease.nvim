-- What setup() does to Vim's fold options, and the fold expression where
-- no language server folds: treesitter's levels, else indentation, as the
-- `sources` option allows; and an error inside it kept instead of lost.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/lib.lua")
lib.run(function(t)
  local crease = require("crease")
  local folds = require("crease.folds")
  local guard = require("crease.guard")
  local ours = require("crease.options").foldexpr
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

  check("Vim's defaults, to begin with", folding(), { now = vims, later = vims })
  crease.setup({ options = false })
  check("options = false: none of them is touched", folding(), { now = vims, later = vims })
  crease.setup({ options = { foldexpr = false } })
  check("foldexpr = false: the level alone", folding(), { now = { "manual", "0", 99 }, later = { "manual", "0", 99 } })
  vim.cmd("set foldlevel=0")
  crease.setup({ options = { foldlevel = false } })
  check(
    "foldlevel = false: the expression alone",
    folding(),
    { now = { "expr", ours, 0 }, later = { "expr", ours, 0 } }
  )
  vim.cmd("set foldmethod=manual foldexpr=0")

  -- four windows before setup(): one as Vim made it, and three set apart
  -- by a `:setlocal`, by diff mode, and by a fold level of their own
  local plain = vim.api.nvim_get_current_win()
  vim.cmd("new")
  local marker = vim.api.nvim_get_current_win()
  vim.cmd("setlocal foldmethod=marker")
  vim.cmd("new")
  local diff = vim.api.nvim_get_current_win()
  vim.cmd("diffthis")
  vim.cmd("new")
  local level = vim.api.nvim_get_current_win()
  vim.cmd("setlocal foldlevel=2")
  check("the four windows as they stand", {
    folding(plain).now,
    folding(marker).now,
    folding(diff).now[1],
    folding(level).now,
  }, { vims, { "marker", "0", 0 }, "diff", { "manual", "0", 2 } })
  crease.setup()
  check("a window that folded Vim's way folds the plugin's", folding(plain), { now = plugins, later = plugins })
  check(
    "a window with a fold method of its own keeps it, but for the level",
    folding(marker).now,
    { "marker", "0", 99 }
  )
  check("a window in diff mode keeps it", folding(diff).now[1], "diff")
  check("a window with a fold level of its own keeps that", folding(level).now, { "expr", ours, 2 })
  check("whatever a window keeps, a buffer opened in it later folds the plugin's way", {
    folding(marker).later,
    folding(diff).later,
    folding(level).later,
  }, { plugins, plugins, plugins })
  vim.api.nvim_set_current_win(marker)
  vim.cmd("new")
  check("a window split from any of them folds the plugin's way", folding().now, plugins)
  vim.cmd("only")
  vim.cmd("enew")
  check("so does another buffer in the same window", folding().now, plugins)
  vim.cmd("tabnew")
  check("and a new tab page", folding().now, plugins)
  vim.cmd("tabclose")
  vim.cmd("set foldlevel=3")
  crease.setup()
  check("a fold level someone chose is left alone", { folding().now[3], folding().later[3] }, { 3, 3 })
  vim.cmd("set foldlevel=99")
  crease.setup()
  check("setup() again changes nothing", folding(), { now = plugins, later = plugins })

  -- someone's own fold expression everywhere, and another in one window:
  -- the first is what setup() replaces, the second is that window's own
  vim.cmd("set foldmethod=expr foldexpr=Mine()")
  local theirs = vim.api.nvim_get_current_win()
  vim.cmd("new")
  local apart = vim.api.nvim_get_current_win()
  vim.cmd("setlocal foldexpr=Other()")
  crease.setup()
  check("a fold expression set everywhere gives way to the plugin's", folding(theirs).now, plugins)
  check("one set in a single window stays", folding(apart).now, { "expr", "Other()", 99 })
  check("and gives way for what is opened in that window later", folding(apart).later, plugins)
  vim.cmd("only")
  vim.cmd("set foldmethod=expr foldexpr=" .. ours)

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
  local health = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  check(":checkhealth shows it", {
    health:find("the fold expression failed", 1, true) ~= nil,
    health:find("treesitter fell over", 1, true) ~= nil,
  }, { true, true })
  vim.cmd("bwipeout!")
  vim.treesitter.foldexpr, vim.notify = treesitter_foldexpr, notify
  fill(lua, "lua")
  check("the fold expression works again once the cause is gone", crease.foldexpr(1), ">1")
end)
