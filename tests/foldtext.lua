-- Which windows draw their folds the plugin's way: the 'foldtext' option
-- taken with the folds and given back with them, and the switches.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local standin = dofile(here .. "/helpers/server.lua")
lib.run(function(t)
  local s = dofile(here .. "/helpers/screen.lua")(t, standin)
  local check, crease, line, ours, vims = s.check, s.crease, s.line, s.ours, s.vims
  local dir, path, file, row, given = s.dir, s.path, s.file, s.row, s.given

  -- which windows draw their folds the plugin's way ------------------------------------------

  vim.cmd("silent only")
  file("b.txt", { "one", "  two", "  three", "four" })
  check("a window that folds a file the plugin's way; what the window starts every buffer with is not touched", {
    vim.wo.foldtext,
    vim.go.foldtext,
  }, { ours, vims })
  vim.cmd("split")
  check("a window split from it", vim.wo.foldtext, ours)
  vim.cmd("close")
  vim.cmd("help help")
  check("a help window is left with Vim's", { vim.bo.buftype, vim.wo.foldtext }, { "help", vims })
  vim.cmd("helpclose")

  -- a fold line chosen for the window in particular, as a filetype plugin would
  vim.filetype.add({ extension = { own = "own" } })
  local group = vim.api.nvim_create_augroup("crease_test_drawn", { clear = true })
  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = "own",
    command = "setlocal foldtext=CreaseTestOwn()",
  })
  file("c.own", { "one", "  two", "  three", "four" })
  check("a window with a fold line of its own keeps it, and folds the plugin's way all the same", {
    vim.bo.filetype,
    vim.wo.foldtext,
    vim.wo.foldexpr == require("crease.window.options").foldexpr,
  }, { "own", "CreaseTestOwn()", true })
  -- one that the configuration gave every window
  vim.cmd("set foldtext=")
  file("d.txt", { "one", "  two", "  three", "four" })
  check("a fold line that every window was told to have gives way", { vim.wo.foldtext, vim.go.foldtext }, { ours, "" })
  vim.go.foldtext = vims

  -- folding another way, by hand: the fold line goes and comes with the folds
  file("e.txt", { "one", "  two", "  three", "four" })
  vim.cmd("setlocal foldmethod=indent")
  check("a window told to fold another way has Vim's fold line at once", { vim.wo.foldmethod, vim.wo.foldtext }, {
    "indent",
    vims,
  })
  vim.cmd("setlocal foldmethod=expr")
  check("and the plugin's when it folds the plugin's way again", vim.wo.foldtext, ours)
  -- not a file after all
  vim.cmd("enew")
  check("a new, empty buffer is a file to be", { vim.wo.foldmethod, vim.wo.foldtext }, { "expr", ours })
  vim.bo.buftype = "nofile"
  check("made into a scratch buffer, its window is given back, fold line and all", {
    vim.wo.foldmethod,
    vim.wo.foldtext,
  }, { "manual", vims })
  vim.cmd("bwipeout!")

  -- diff mode folds what did not change: no block of code
  vim.fn.writefile({ "same", "same", "same", "same", "same", "same", "same", "same", "left" }, dir .. "/left.txt")
  vim.fn.writefile({ "same", "same", "same", "same", "same", "same", "same", "same", "right" }, dir .. "/right.txt")
  local function both()
    local out = {}
    for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      out[#out + 1] = vim.wo[win].foldmethod .. " | " .. vim.wo[win].foldtext
    end
    return out
  end
  vim.cmd("silent only")
  vim.cmd.edit(path("left.txt"))
  check("before a diff", both(), { "expr | " .. ours })
  vim.cmd("diffsplit " .. path("right.txt"))
  check("in diff mode the folds are diff's and the fold line Vim's, in both windows", both(), {
    "diff | " .. vims,
    "diff | " .. vims,
  })
  vim.cmd("redraw")
  check("and reads as Vim's", row(1):find("+--  2 lines: same", 1, true) ~= nil, true)
  vim.cmd("diffoff!")
  t.wait(20)
  check("diff mode left: the plugin's folds and fold line again", both(), { "expr | " .. ours, "expr | " .. ours })
  vim.cmd("silent only")

  -- Neovims started as people start theirs
  local setup = "require('crease').setup()\n"
  local reads = "return { vim.bo.buftype, vim.wo.foldmethod, vim.wo.foldtext }"
  local child = lib.child({ cwd = dir, init = setup, args = { "b.txt" } })
  check("setup() in the init: a file from the command line", child.lua(reads), { "", "expr", ours })
  child.lua("vim.cmd('split') vim.cmd('terminal true')")
  check("a terminal in a window split from it is left with Vim's", child.lua(reads), { "terminal", "manual", vims })
  -- Neovim's own colours, never a colourscheme loaded: 'background' recolours
  -- ordinary text and no ColorScheme event says so (a terminal found to
  -- be light, a moment after startup)
  local colours = [[
    local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
    local text = vim.api.nvim_get_hl(0, { name = "CreaseText" })
    return { vim.g.colors_name == nil, text.fg ~= nil and text.fg == normal.fg, normal.fg }
  ]]
  local dark = child.lua(colours)
  child.lua("vim.o.background = 'light'")
  local light = child.lua(colours)
  check("with no colourscheme loaded, 'background' changed: uncoloured text follows ordinary text", {
    dark[1],
    dark[2],
    light[2],
    light[3] ~= dark[3],
  }, { true, true, true, true })
  child.stop()
  child = lib.child({ cwd = dir, args = { "b.txt" } })
  check("no setup(): Vim's", child.lua(reads), { "", "manual", vims })
  child.lua(setup)
  check("setup() called late: the window that is there", child.lua(reads), { "", "expr", ours })
  child.stop()
  child = lib.child({ cwd = dir, init = setup, args = { "-d", "left.txt", "right.txt" } })
  check("started in diff mode: Vim's", child.lua(reads), { "", "diff", vims })
  child.lua("vim.cmd('diffoff!')")
  check("and the plugin's once it is left", child.lua(reads), { "", "expr", ours })
  child.stop()

  -- the switches
  local count = 0
  --- How a file opened after setup(opts) folds and draws its folds.
  local function after(opts)
    crease.setup(opts)
    count = count + 1
    file("switch" .. count .. ".txt", { "one", "  two", "  three", "four" })
    return { vim.wo.foldmethod, vim.wo.foldtext }
  end
  check("`line.enabled` off: the folds, and Vim's fold line", after({ line = { enabled = false } }), { "expr", vims })
  check("`options.foldtext` off: the same", after({ options = { foldtext = false } }), { "expr", vims })
  check("`options` off: neither", after({ options = false }), { "manual", vims })
  -- any fold can be drawn, however it was made
  vim.cmd("setlocal foldtext=" .. ours)
  vim.cmd("2,3fold")
  check("the fold line set by hand draws a fold made by hand", given(2), "  two ...")
  vim.cmd("normal! zE")
  check("`options.foldexpr` off: neither", after({ options = { foldexpr = false } }), { "manual", vims })
  vim.cmd("setlocal foldmethod=expr foldexpr=" .. require("crease.window.options").foldexpr)
  vim.cmd("doautocmd BufWinEnter")
  check("but a window made to fold the plugin's way by hand gets the fold line with the folds", {
    vim.wo.foldmethod,
    vim.wo.foldtext,
  }, { "expr", ours })
  check("the defaults again", after(), { "expr", ours })
end)
