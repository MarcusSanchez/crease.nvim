-- A closed fold hides the signs of its lines. The sign of the worst
-- diagnostic in what a fold hides is shown on the fold's line, as Neovim
-- would show it on the diagnostic's own: by window, put right when Vim is
-- idle and when a diagnostic changes.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local standin = dofile(here .. "/helpers/server.lua")
lib.run(function(t)
  local s = dofile(here .. "/helpers/screen.lua")(t, standin)
  local check, folded, line = s.check, s.folded, s.line
  local api = vim.api
  local severity = vim.diagnostic.severity
  local source = api.nvim_create_namespace("crease_test_signs")

  --- The buffer's diagnostics, each `{ line, col, last line, end col,
  --- severity }`: lines counted from 1, columns from 0, the end left out.
  local function diagnosed(buf, list)
    local out = {}
    for _, d in ipairs(list) do
      out[#out + 1] = {
        lnum = d[1] - 1,
        col = d[2],
        end_lnum = d[3] - 1,
        end_col = d[4],
        severity = d[5] or severity.ERROR,
        message = "a diagnostic",
      }
    end
    vim.diagnostic.set(source, buf, out)
  end
  --- Vim is idle: what the plugin does then, it does now.
  local function idle()
    api.nvim_exec_autocmds("SafeState", {})
  end
  --- The plugin's own namespaces for signs, by id.
  local function spaces()
    local out = {}
    for name, id in pairs(api.nvim_get_namespaces()) do
      if name:match("^crease_signs") then
        out[#out + 1] = id
      end
    end
    table.sort(out)
    return out
  end
  --- The signs the plugin has placed for a window, in the buffer it
  --- shows: each as "line text group", a number's group after it and its
  --- priority where asked.
  local function signs(win, more)
    local buf, out = api.nvim_win_get_buf(win), {}
    for _, id in ipairs(spaces()) do
      if vim.tbl_contains(api.nvim__ns_get(id).wins, win) then
        for _, m in ipairs(api.nvim_buf_get_extmarks(buf, id, 0, -1, { details = true })) do
          local d = m[4]
          local said = (m[2] + 1) .. " " .. vim.trim(d.sign_text or "") .. " " .. tostring(d.sign_hl_group)
          if more then
            said = said .. " " .. tostring(d.number_hl_group) .. " " .. tostring(d.priority)
          end
          out[#out + 1] = said
        end
      end
    end
    table.sort(out)
    return out
  end
  --- The two cells of a window's sign column on a row of it, drawn.
  local function gutter(win, row)
    vim.cmd("redraw")
    local at = vim.fn.win_screenpos(win)
    return vim.fn.screenstring(at[1] + row - 1, at[2]) .. vim.fn.screenstring(at[1] + row - 1, at[2] + 1)
  end

  local buf = folded("signs.txt", {
    "one {", --      1
    "  two", --      2
    "  three", --    3
    "}", --          4
    "four {", --     5
    "  five {", --   6
    "    six", --    7
    "  }", --        8
    "}", --          9
    "last", --      10
  }, { { 0, 3 }, { 4, 8 }, { 5, 7 } })
  local win = api.nvim_get_current_win()
  vim.wo.signcolumn = "yes"
  api.nvim_win_set_cursor(win, { 10, 0 })

  -- a fold closed over a diagnostic --------------------------------------------------------------

  vim.cmd("normal! zM")
  idle()
  check("closed folds and no diagnostic: no sign, and no namespace made for any", { signs(win), #spaces() }, { {}, 0 })
  diagnosed(buf, { { 2, 2, 2, 5 } })
  check("a diagnostic comes in a line a closed fold hides: its sign on the fold's line, with no key typed", {
    signs(win),
    gutter(win, 1),
    gutter(win, 2),
  }, { { "1 E DiagnosticSignError" }, "E ", "  " })
  local before = line.build(buf, 1, 4)
  check("the fold line reads as it did", (s.row(1):gsub("^E ", "")), "one { ... }")
  vim.cmd("normal! zR")
  idle()
  check("the fold opened: the sign is gone from its first line, and Neovim's own shows where it is", {
    signs(win),
    gutter(win, 1),
    gutter(win, 2),
  }, { {}, "  ", "E " })
  vim.cmd("normal! zM")
  idle()
  check("closed again: back", { signs(win), gutter(win, 1) }, { { "1 E DiagnosticSignError" }, "E " })
  check("and the fold line's pieces are what they were", vim.deep_equal(line.build(buf, 1, 4), before), true)
  diagnosed(buf, { { 4, 0, 4, 1, severity.WARN } })
  check("a diagnostic on the fold's last line is hidden too", signs(win), { "1 W DiagnosticSignWarn" })
  diagnosed(buf, { { 2, 2, 2, 5, severity.HINT }, { 3, 2, 3, 5, severity.ERROR }, { 3, 2, 3, 5, severity.WARN } })
  check("of several kinds hidden, the worst", signs(win), { "1 E DiagnosticSignError" })
  diagnosed(buf, { { 2, 2, 2, 5, severity.ERROR }, { 3, 2, 3, 5, severity.HINT } })
  check("the worst first in the buffer, a lesser one after it: the worst still", signs(win), {
    "1 E DiagnosticSignError",
  })
  diagnosed(buf, {})
  check("the diagnostics gone: no sign", { signs(win), gutter(win, 1) }, { {}, "  " })

  -- (Insert mode entered on a closed fold opens it, and it is closed
  -- again when Vim is idle after Insert mode is left: later in that idle
  -- moment than the signs are put right)
  diagnosed(buf, { { 2, 2, 2, 5 } })
  api.nvim_win_set_cursor(win, { 1, 0 })
  idle()
  api.nvim_feedkeys(api.nvim_replace_termcodes("i<Esc>", true, false, true), "x", false)
  local open_for_a_moment = vim.fn.foldclosed(1)
  idle()
  check("a fold opened for Insert mode and closed again when Vim is idle: closed with its sign", {
    open_for_a_moment,
    vim.fn.foldclosed(1),
    signs(win),
  }, { -1, 1, { "1 E DiagnosticSignError" } })
  api.nvim_win_set_cursor(win, { 10, 0 })
  idle()
  diagnosed(buf, {})

  -- against the first line's own -----------------------------------------------------------------

  diagnosed(buf, { { 1, 0, 1, 3, severity.ERROR }, { 2, 2, 2, 5, severity.WARN } })
  check("the fold's first line has a worse one of its own: Neovim's sign there stands, and none is added", {
    signs(win),
    gutter(win, 1),
  }, { {}, "E " })
  diagnosed(buf, { { 1, 0, 1, 3, severity.WARN }, { 2, 2, 2, 5, severity.WARN } })
  check("one as bad as what is hidden: none added", signs(win), {})
  diagnosed(buf, { { 1, 0, 1, 3, severity.HINT }, { 1, 4, 1, 5, severity.ERROR }, { 2, 2, 2, 5, severity.WARN } })
  local lesser_first = signs(win)
  diagnosed(buf, { { 1, 0, 1, 3, severity.ERROR }, { 1, 4, 1, 5, severity.HINT }, { 2, 2, 2, 5, severity.WARN } })
  check(
    "the first line has two of its own, a lesser and a worse: it is the worse one that counts, whichever comes first",
    {
      lesser_first,
      signs(win),
    },
    { {}, {} }
  )
  diagnosed(buf, { { 1, 0, 1, 3, severity.WARN }, { 2, 2, 2, 5, severity.ERROR } })
  check("a lesser one than what is hidden: the worse is added over it, and is the one drawn", {
    signs(win, true),
    gutter(win, 1),
  }, { { "1 E DiagnosticSignError nil 11" }, "E " })
  vim.diagnostic.config({ severity_sort = true })
  idle()
  check("with the signs sorted by severity: still over the first line's own", {
    signs(win, true),
    gutter(win, 1),
  }, { { "1 E DiagnosticSignError nil 13" }, "E " })
  vim.diagnostic.config({ severity_sort = false })
  diagnosed(buf, {})

  -- a fold in a fold -----------------------------------------------------------------------------

  diagnosed(buf, { { 7, 4, 7, 7 } })
  check("a diagnostic in a closed fold inside a closed fold: on the line that is drawn, the outer's", signs(win), {
    "5 E DiagnosticSignError",
  })
  vim.cmd("normal! 5Gzo")
  idle()
  check("the outer opened, the inner closed still: on the inner's line", { signs(win), vim.fn.foldclosed(6) }, {
    { "6 E DiagnosticSignError" },
    6,
  })
  vim.cmd("normal! zR")
  idle()
  vim.cmd("normal! zM")
  api.nvim_win_set_cursor(win, { 10, 0 })
  api.nvim_exec_autocmds("User", { pattern = "CreaseFolded", modeline = false, data = { buf = buf } })
  check(
    "the buffer's folds made anew, as at a server's answer: the signs are put right then, no idle moment waited for",
    {
      signs(win),
    },
    { { "5 E DiagnosticSignError" } }
  )
  idle()
  -- (the other closed fold hides no sign: once seen so, it is not asked
  -- again. One thing is asked of each source at every idle moment:
  -- whether Neovim shows any sign of it at all, in the whole buffer)
  local get, asked, any = api.nvim_buf_get_extmarks, 0, 0
  api.nvim_buf_get_extmarks = function(b, ns, from, to, opts)
    if from == 0 and to == -1 and opts and opts.limit == 1 then
      any = any + 1
    else
      asked = asked + 1
    end
    return get(b, ns, from, to, opts)
  end
  idle()
  api.nvim_buf_get_extmarks = get
  check("an idle moment with nothing changed asks for no fold's marks, of a fold that hides none either", {
    asked,
    any,
    vim.fn.foldclosed(1),
    signs(win),
  }, { 0, 1, 1, { "5 E DiagnosticSignError" } })

  -- the settings for diagnostics -----------------------------------------------------------------

  -- (hidden by a call and shown again, with no word of a change: the
  -- sign follows at the idle moment after each)
  vim.diagnostic.hide(source, buf)
  idle()
  local hid = signs(win)
  vim.diagnostic.show(source, buf)
  idle()
  check("diagnostics hidden by a call, and shown again: gone, and back", { hid, signs(win) }, {
    {},
    { "5 E DiagnosticSignError" },
  })
  vim.diagnostic.enable(false, { bufnr = buf })
  idle()
  local off = signs(win)
  vim.diagnostic.enable(true, { bufnr = buf })
  idle()
  check("diagnostics switched off for the buffer, and on: gone, and back", { off, signs(win) }, {
    {},
    { "5 E DiagnosticSignError" },
  })
  vim.diagnostic.enable(false, { ns_id = source })
  idle()
  off = signs(win)
  vim.diagnostic.enable(true, { ns_id = source })
  idle()
  check("one source of diagnostics switched off, and on: gone, and back", { off, signs(win) }, {
    {},
    { "5 E DiagnosticSignError" },
  })
  vim.diagnostic.config({ signs = false }, source)
  idle()
  check("signs switched off for diagnostics: none on a fold's line either", signs(win), {})
  vim.diagnostic.config({ signs = true }, source)
  idle()
  check("on again, with nothing else changed: back", signs(win), { "5 E DiagnosticSignError" })
  vim.diagnostic.config({
    signs = { text = { [severity.ERROR] = "X" }, numhl = { [severity.ERROR] = "DiagnosticSignError" } },
  }, source)
  idle()
  check("a sign of the user's own, and a group for the line's number: the fold's line has both", {
    signs(win, true),
    gutter(win, 2),
  }, { { "5 X DiagnosticSignError DiagnosticSignError 10" }, "X " })
  vim.diagnostic.config(
    { signs = { text = { [severity.ERROR] = "Y" }, numhl = { [severity.ERROR] = "DiagnosticSignError" } } },
    source
  )
  idle()
  check("the sign's text alone made another: the fold's line follows", signs(win), { "5 Y DiagnosticSignError" })
  vim.diagnostic.config(
    { signs = { text = { [severity.ERROR] = "" }, numhl = { [severity.ERROR] = "DiagnosticSignError" } } },
    source
  )
  idle()
  check("a kind with a group for the line's number and no sign: the fold's line has that", signs(win, true), {
    "5  DiagnosticSignError DiagnosticSignError 10",
  })
  vim.diagnostic.config({ signs = { text = { [severity.ERROR] = "" } } }, source)
  idle()
  check("a kind the user has given no sign: none on the fold's line", signs(win), {})
  -- (signs that come to a fold line which had none, with no word of a
  -- change: they are found at the next change of a diagnostic)
  vim.diagnostic.config({ signs = true }, source)
  diagnosed(buf, { { 7, 4, 7, 7 } })
  check("the usual sign again", signs(win), { "5 E DiagnosticSignError" })
  -- (Neovim shows a diagnostic that comes while text is typed when Insert
  -- mode is left, and says nothing of a change then)
  diagnosed(buf, {})
  _G.crease_test_typed = function()
    diagnosed(buf, { { 7, 4, 7, 7 } })
  end
  local keys = api.nvim_replace_termcodes("i<Cmd>lua crease_test_typed()<CR><Esc>", true, false, true)
  api.nvim_feedkeys(keys, "x", false)
  local at_once = signs(win)
  idle()
  check("a diagnostic that came in Insert mode: its sign at the idle moment after Insert mode is left", {
    vim.fn.mode(),
    at_once,
    signs(win),
  }, { "n", {}, { "5 E DiagnosticSignError" } })

  -- by window ------------------------------------------------------------------------------------

  vim.cmd("vsplit")
  local other = api.nvim_get_current_win()
  vim.wo[other].signcolumn = "yes"
  vim.cmd("normal! zR")
  idle()
  vim.cmd("wincmd p")
  idle()
  check("the file in two windows, the fold closed in one and open in the other: the sign in the one alone", {
    signs(win),
    signs(other),
    gutter(win, 2),
    gutter(other, 5),
    gutter(other, 7),
  }, { { "5 E DiagnosticSignError" }, {}, "E ", "  ", "E " })
  api.nvim_set_current_win(other)
  diagnosed(buf, { { 7, 4, 7, 7, severity.WARN } })
  check("a diagnostic changes with the other window current: each window's folds are asked of itself", {
    signs(win),
    signs(other),
  }, { { "5 W DiagnosticSignWarn" }, {} })
  diagnosed(buf, { { 7, 4, 7, 7 } })
  api.nvim_set_current_win(win)
  local given = {}
  for _, id in ipairs(spaces()) do
    given[#given + 1] = api.nvim__ns_get(id).wins
  end
  check("each window that has had a sign has a namespace given to it alone", #given >= 1 and given[1], { win })
  api.nvim_set_current_win(other)
  vim.cmd("normal! zM")
  idle()
  check("closed in the other too: each has its own", { signs(win), signs(other), #spaces() }, {
    { "5 E DiagnosticSignError" },
    { "5 E DiagnosticSignError" },
    2,
  })
  vim.cmd("close")
  idle()
  local left = 0
  for _, id in ipairs(spaces()) do
    left = left + #api.nvim_buf_get_extmarks(buf, id, 0, -1, {})
  end
  check("the other window closed: its sign is gone with it, the first window's stands", { left, signs(win) }, {
    1,
    { "5 E DiagnosticSignError" },
  })
  vim.cmd("split")
  local third = api.nvim_get_current_win()
  idle()
  check("a new window on the file takes the namespace the closed one had", { signs(third), #spaces() }, {
    { "5 E DiagnosticSignError" },
    2,
  })
  -- (a window may go with no word of it: closed with autocommands off)
  vim.cmd("noautocmd close")
  vim.cmd("split")
  local after = api.nvim_get_current_win()
  idle()
  left = 0
  for _, id in ipairs(spaces()) do
    left = left + #api.nvim_buf_get_extmarks(buf, id, 0, -1, {})
  end
  check("a window that went with no word of it: its sign and its namespace are taken back when one is wanted", {
    signs(after),
    #spaces(),
    left,
  }, { { "5 E DiagnosticSignError" }, 2, 2 })
  vim.cmd("close")
  idle()

  -- what the window shows ------------------------------------------------------------------------

  local long = {}
  for n = 1, 40 do
    long[n] = "line " .. n
  end
  vim.list_extend(long, { "far {", "  away", "}" })
  local far = folded("far.txt", long, { { 40, 42 } })
  vim.wo.signcolumn = "yes"
  idle()
  check("another file in the window: the first file has no sign of the plugin's left", {
    #api.nvim_buf_get_extmarks(buf, spaces()[1], 0, -1, {}) + #api.nvim_buf_get_extmarks(buf, spaces()[2], 0, -1, {}),
  }, { 0 })
  vim.cmd("normal! zM")
  diagnosed(far, { { 42, 2, 42, 5 } })
  api.nvim_win_set_cursor(win, { 1, 0 })
  vim.cmd("normal! zt")
  idle()
  check("a closed fold below what the window shows: no sign is kept for it", { vim.fn.line("w$") < 41, signs(win) }, {
    true,
    {},
  })
  vim.cmd("normal! G")
  idle()
  check("scrolled into view: its sign is there at the idle moment, and drawn on its row", {
    signs(win),
    gutter(win, vim.fn.winline()),
  }, { { "41 E DiagnosticSignError" }, "E " })
  local function marks()
    local out = {}
    for _, id in ipairs(spaces()) do
      for _, m in ipairs(api.nvim_buf_get_extmarks(far, id, 0, -1, {})) do
        out[#out + 1] = id .. ":" .. m[1] .. "@" .. (m[2] + 1)
      end
    end
    return table.concat(out, " ")
  end
  local stood = marks()
  local top = vim.fn.line("w0")
  vim.cmd("normal! \5")
  idle()
  check("scrolled a line with the fold in view still: the very mark stands, none is placed anew", {
    vim.fn.line("w0") == top + 1,
    marks() == stood,
    stood ~= "",
  }, { true, true, true })
  vim.cmd("normal! gg")
  idle()
  check("and out of view again: gone", signs(win), {})
  -- (lines that are not drawn at all, above a fold the window shows)
  if pcall(api.nvim_buf_set_extmark, far, source, 1, 0, { end_row = 30, conceal_lines = "" }) then
    vim.wo.conceallevel = 2
    vim.cmd("redraw")
    idle()
    check("thirty lines hidden whole above the fold bring it into view: it has its sign", {
      vim.fn.line("w$") >= 41,
      signs(win),
    }, { true, { "41 E DiagnosticSignError" } })
    api.nvim_buf_clear_namespace(far, source, 0, -1)
    vim.wo.conceallevel = 0
    diagnosed(far, { { 42, 2, 42, 5 } })
    idle()
  end
  vim.cmd("split")
  api.nvim_win_set_cursor(win, { 41, 0 })
  api.nvim_exec_autocmds("WinScrolled", { pattern = tostring(win) })
  check("a window that is not the current one scrolls: its signs are put right for what it shows now", {
    api.nvim_get_current_win() ~= win,
    signs(win),
  }, { true, { "41 E DiagnosticSignError" } })
  vim.cmd("close")
  api.nvim_win_set_cursor(win, { 41, 0 })
  idle()
  -- (what the event tells of is not all windows: "all" among them, a word and no window)
  local had = { #spaces(), marks() }
  api.nvim_exec_autocmds("WinScrolled", { pattern = "all" })
  api.nvim_exec_autocmds("WinScrolled", { pattern = "0" })
  check("a scroll's event names what is no window: nothing is made of it, no namespace and no second sign", {
    had[2] ~= "",
    #spaces() == had[1],
    marks() == had[2],
  }, { true, true, true })
  api.nvim_win_set_cursor(win, { 1, 0 })
  idle()

  -- what it costs a file with no diagnostic --------------------------------------------------------

  local clean = folded("clean.txt", { "a {", "  b", "}", "c" }, { { 0, 2 } })
  vim.wo.signcolumn = "yes"
  vim.cmd("normal! zM")
  idle()
  local real, calls = api.nvim_buf_get_extmarks, 0
  api.nvim_buf_get_extmarks = function(...)
    calls = calls + 1
    return real(...)
  end
  idle()
  api.nvim_buf_get_extmarks = real
  check("a file no source has a diagnostic in: an idle moment asks for no mark at all", {
    calls,
    vim.fn.foldclosed(1),
    api.nvim_win_get_buf(win) == clean,
  }, { 0, 1, true })

  -- without the call that gives a namespace to a window -------------------------------------------

  local give = api.nvim__ns_set
  api.nvim__ns_set = function()
    error("no such call")
  end
  vim.cmd("split")
  local fourth = api.nvim_get_current_win()
  diagnosed(clean, { { 2, 2, 2, 3 } })
  local placed = 0
  for _, id in ipairs(spaces()) do
    placed = placed + #api.nvim_buf_get_extmarks(clean, id, 0, -1, {})
  end
  local drawn = gutter(fourth, 1)
  api.nvim__ns_set = give
  check("a Neovim that cannot give a namespace to a window: the sign is placed all the same", {
    placed,
    drawn,
  }, { 2, "E " })
  vim.cmd("close")
  idle()

  -- (another file in the window whose diagnostics have changed as often,
  -- and from as many sources: nothing tells the two apart but the buffer.
  -- Its diagnostic comes while it is in no window, and it is brought
  -- back into this one with no folds made anew.)
  local twin = folded("twin.txt", { "a {", "  b", "}", "c" }, { { 0, 2 } })
  vim.cmd("normal! zM")
  vim.cmd("buffer " .. clean)
  idle()
  diagnosed(twin, { { 2, 2, 2, 3 } })
  vim.cmd("buffer " .. twin)
  vim.wo.signcolumn = "yes"
  idle()
  local stray = 0
  for _, id in ipairs(spaces()) do
    stray = stray + #api.nvim_buf_get_extmarks(clean, id, 0, -1, {})
  end
  check("a file like the last in every count but its buffer: its sign, and none left in the other", {
    vim.fn.foldclosed(1),
    signs(win),
    stray,
  }, { 1, { "1 E DiagnosticSignError" }, 0 })
  vim.cmd("buffer " .. clean)
  idle()

  -- an edit under a fold seen to hide none ----------------------------------------------------------

  -- (folds from the syntax tree, which follow the text: a function is
  -- deleted and the next one stands on its lines)
  vim.cmd.edit(vim.fn.fnameescape(s.dir .. "/moved.lua"))
  local moved = api.nvim_get_current_buf()
  api.nvim_buf_set_lines(moved, 0, -1, false, {
    "local function a()",
    "  local x = 1",
    "  return x",
    "end",
    "",
    "local function b()",
    "  local y = 2",
    "  return y",
    "end",
  })
  vim.wo.signcolumn = "yes"
  vim.wait(2000, function()
    vim.cmd("normal! zx")
    return vim.fn.foldlevel(2) > 0
  end, 50)
  diagnosed(moved, { { 7, 8, 7, 9 } })
  vim.cmd("normal! zRggzc")
  idle()
  local first_fold = { vim.fn.foldclosed(1), vim.fn.foldclosedend(1), signs(win) }
  vim.cmd("silent normal! dddd")
  vim.wait(2000, function()
    vim.cmd("normal! zx")
    return vim.fn.foldlevel(2) > 0
  end, 50)
  vim.cmd("normal! zRggzc")
  idle()
  check("a fold that hid no sign is deleted and one that hides a sign stands on the same lines: it has its sign", {
    first_fold,
    { vim.fn.getline(1), vim.fn.foldclosed(1), vim.fn.foldclosedend(1) },
    signs(win),
  }, { { 1, 4, {} }, { "local function b()", 1, 4 }, { "1 E DiagnosticSignError" } })
  vim.cmd("bwipeout!")
  vim.cmd("buffer " .. clean)
  idle()

  -- a status column of the user's own ---------------------------------------------------------------

  -- (it may keep a buffer's signs for a moment: it is drawn once more a
  -- moment after a sign has changed. Neovim's own column is not.)
  local redraw, asked_for = api.nvim__redraw, {}
  api.nvim__redraw = function(opts)
    asked_for[#asked_for + 1] = { opts.win == win, opts.statuscolumn }
  end
  vim.cmd("normal! zR")
  idle()
  vim.cmd("normal! zM")
  idle()
  t.wait(200)
  local stock = #asked_for
  vim.wo.statuscolumn = "%s%l "
  vim.cmd("normal! zR")
  idle()
  vim.cmd("normal! zM")
  idle()
  t.wait(200)
  local own = vim.deepcopy(asked_for)
  idle()
  t.wait(200)
  api.nvim__redraw = redraw
  vim.wo.statuscolumn = ""
  check("a sign changed under a status column of the user's own: that column is drawn once more, a moment later", {
    stock,
    own,
    #asked_for,
  }, { 0, { { true, true } }, 1 })

  -- folds that are not the plugin's ---------------------------------------------------------------

  check("(the plugin's fold, closed over the diagnostic, has its sign)", signs(win), { "1 E DiagnosticSignError" })
  vim.cmd("noautocmd setlocal foldmethod=manual")
  vim.cmd("normal! zE")
  vim.cmd("1,3fold")
  idle()
  check("a fold of the user's own making, closed over the diagnostic: the plugin adds no sign", {
    vim.fn.foldclosed(1),
    signs(win),
  }, { 1, {} })
end)
