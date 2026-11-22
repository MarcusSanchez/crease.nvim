-- The caret's switches: whether there is one at all, whether Vim's own
-- cursor is hidden while it shows, and whether a word motion that crosses
-- a fold's dots opens the fold. On a file folded by indentation.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

lib.run(function(t)
  local check = t.check
  local crease, caret, line = require("crease"), require("crease.caret"), require("crease.line")
  vim.fn.writefile({ "a", "\tb", "\tc", "d e" }, "f.txt")
  local hor = "block,hor,mark,percent,quickfix,search,tag,undo"
  check("Vim's own 'foldopen' has `hor`", vim.o.foldopen, hor)
  local function has_hor()
    return vim.list_contains(vim.opt.foldopen:get(), "hor")
  end
  local function listening()
    return #vim.api.nvim_get_autocmds({ group = "crease_caret" })
  end
  --- The file shown anew, its fold closed, the caret on its first cell;
  --- the plugin set up with `opts` first.
  local function closed(opts)
    crease.setup(opts)
    vim.cmd("silent! bwipeout!")
    vim.cmd.edit("f.txt")
    vim.cmd("normal! zR")
    vim.cmd("normal! 2Gzc")
    assert(vim.fn.foldclosed(2) == 2 and vim.fn.foldclosedend(2) == 3, "no fold of the lines 2..3")
    caret.refresh()
  end
  local function cursor()
    local c = vim.api.nvim_win_get_cursor(0)
    return c[1] .. ":" .. c[2]
  end

  -- the caret as a whole
  crease.setup()
  check("set up: the fold line draws a caret, and `hor` is out of 'foldopen'", {
    line.caret == caret.cell_at,
    has_hor(),
    listening() > 0,
  }, { true, false, true })
  crease.setup({ caret = { enabled = false } })
  check("switched off: no caret is drawn, nothing listens, and 'foldopen' has its `hor` back", {
    line.caret,
    has_hor(),
    listening(),
  }, { nil, true, 0 })
  -- (given back only if it was taken)
  vim.o.foldopen = "block,mark"
  crease.setup()
  crease.setup({ caret = { enabled = false } })
  check("a 'foldopen' that had no `hor` gets none when the caret is switched off", vim.o.foldopen, "block,mark")
  vim.o.foldopen = hor

  -- Vim's own cursor
  local guicursor = vim.o.guicursor
  closed()
  check("on a closed fold the caret shows, and Vim's own cursor is hidden", {
    caret.state(vim.api.nvim_get_current_win()) ~= nil,
    caret.hidden(),
    vim.o.guicursor ~= guicursor,
  }, { true, guicursor, true })
  closed({ caret = { hide_cursor = false } })
  check("hide_cursor off: the caret shows, and the cursor is as it was", {
    caret.state(vim.api.nvim_get_current_win()) ~= nil,
    caret.hidden(),
    vim.o.guicursor,
  }, { true, nil, guicursor })
  -- switched off with the cursor hidden: it comes back
  closed()
  assert(caret.hidden() ~= nil, "the cursor is not hidden")
  crease.setup({ caret = { enabled = false } })
  check("the caret switched off while it shows: Vim's cursor is back", { caret.hidden(), vim.o.guicursor }, {
    nil,
    guicursor,
  })

  -- A word motion that crosses the dots opens the fold and goes on inside,
  -- or passes the fold by: as the motion says, or as the option says where
  -- the motion says nothing. On a fold with text after its dots (a
  -- server's: a wrapped signature), from the word before them.
  local standin = dofile(here .. "/server.lua")
  local server = standin.new()
  server.ranges = standin.ranges({ { 0, 2 }, { 3, 4 } })
  vim.filetype.add({ extension = { sfx = "standinft" } })
  server.enable({ "standinft" })
  vim.fn.writefile({ "func h(", "\ta int,", "\tb int,", ") (int, error) {", "\treturn a", "}" }, "sig.sfx")
  local function after(opts, cross)
    crease.setup(opts)
    vim.cmd("silent! bwipeout!")
    vim.cmd.edit("sig.sfx")
    vim.wait(2000, function()
      return require("crease.ranges").has(0)
    end, 5)
    t.wait(30)
    vim.cmd("normal! zR")
    assert(require("crease.folds").close_exact(1, 4), "no fold of the signature")
    assert(vim.trim(vim.fn.foldtextresult(1)) == "func h( ... ) (int, error) {", vim.fn.foldtextresult(1))
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    caret.refresh()
    -- to the next word of letters and digits, by search: from `func` to
    -- `h`, and from there to one beyond the dots. (Vim's own W would
    -- land on the dots themselves, which opens the fold either way.)
    local function word()
      vim.fn.search([[\w\+]], "")
    end
    caret.motion("e", word, false)
    assert(cursor() == "1:5", "not on the `h`: " .. cursor())
    caret.motion("e", word, cross)
    return { vim.fn.foldclosed(1), cursor() }
  end
  check("a word motion that crosses the dots opens the fold, and goes on inside", after(nil, true), { -1, "2:1" })
  check("one that does not passes them by, the fold closed", after(nil, false), { 1, "4:3" })
  check("a motion that does not say crosses", after(nil), { -1, "2:1" })
  check("`cross` off: one that does not say passes the dots by", after({ caret = { cross = false } }), { 1, "4:3" })
  check("one that says it crosses does, whatever the option", after({ caret = { cross = false } }, true), { -1, "2:1" })

  -- Vim's own word motions run in a copy of the buffer, each closed fold
  -- its one drawn line. Nothing is folded in the copy, whatever the window
  -- it is run from folds.
  local function own(opts)
    crease.setup(opts)
    vim.cmd("silent! bwipeout!")
    vim.cmd.edit("sig.sfx")
    vim.wait(2000, function()
      return require("crease.ranges").has(0)
    end, 5)
    t.wait(30)
    vim.cmd("normal! zR")
    assert(require("crease.folds").close_exact(1, 4), "no fold of the signature")
    vim.api.nvim_win_set_cursor(0, { 1, 0 })
    caret.refresh()
    caret.motion("W")
    return cursor()
  end
  check("Vim's own W from the first word of a fold line: onto the next", own(), "1:5")
end)
