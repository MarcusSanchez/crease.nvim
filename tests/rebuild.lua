-- Between an edit and the server's answer to it, and through the rebuild
-- when the answer comes: the ranges move with their lines, Vim's folds are
-- worked out again in every window, what was closed stays closed and
-- nothing else closes, and all of it waits while someone is typing. On the
-- stand-in server, so that the answer comes when the suite says.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local standin = dofile(here .. "/helpers/server.lua")
lib.run(function(t)
  local check = t.check
  local ranges = require("crease.ranges")
  local folds = require("crease.window.folds")
  require("crease").setup()
  local rebuilt = {}
  vim.api.nvim_create_autocmd("User", {
    pattern = "CreaseRebuilt",
    callback = function(ev)
      rebuilt[#rebuilt + 1] = ev.data.buf
    end,
  })
  local dir = vim.fn.fnamemodify(vim.env.CREASE_LOG, ":h")
  -- No two lines alike, so that a range can be found again by its first
  -- and last line whatever has happened to the lines around them.
  local text = { "fn a() {", "  x", "} // a", "", "fn b() {", "  if y {", "    z", "  } // i", "} // b" }
  local marks = { { "fn a", "// a" }, { "fn b", "// b" }, { "if y", "// i" } }
  local A, B, I = { 0, 1 }, { 4, 7 }, { 5, 6 } -- as a server sends them: 0-based, a line short of the closer
  local all, all_and_a_line = "111012221", "1110122210" -- Vim's fold level of each line, with all three

  local function spans(list)
    local out = {}
    for _, r in ipairs(list or {}) do
      out[#out + 1] = (r[1] or r.start) .. ".." .. (r[2] or r.stop)
    end
    return table.concat(out, " ")
  end
  local function known(buf)
    return ranges.has(buf or 0) and spans(ranges.ranges(buf or 0)) or "none"
  end
  local function closed(win)
    return spans(folds.closed(win or 0))
  end
  local function levels(win)
    return vim.api.nvim_win_call(win or 0, function()
      local out = {}
      for line = 1, vim.api.nvim_buf_line_count(0) do
        out[line] = vim.fn.foldlevel(line)
      end
      return table.concat(out, "")
    end)
  end
  local function settle()
    t.wait(30)
  end
  --- Where the marked ranges are in the buffer now: `{ first, last }` in
  --- 1-based lines, for each whose two lines are both still there.
  local function found(buf)
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    local function line_of(tag)
      for number, line in ipairs(lines) do
        if line:find(tag, 1, true) then
          return number
        end
      end
    end
    local out = {}
    for _, mark in ipairs(marks) do
      local first, last = line_of(mark[1]), line_of(mark[2])
      if first and last and last > first then
        out[#out + 1] = { first, last }
      end
    end
    return out
  end
  --- What a server would answer for the buffer as it is now, as 0-based
  --- pairs: nothing for a block with no line between its first and last.
  local function true_answer(buf)
    local out = {}
    for _, r in ipairs(found(buf)) do
      if r[2] - r[1] >= 2 then
        out[#out + 1] = { r[1] - 1, r[2] - 2 }
      end
    end
    return out
  end

  local rebuild = vim._foldupdate -- Neovim's own way to work a window's folds out again
  local server, buf ---@type tests.Server, integer
  local files = 0
  local function stop()
    local client = server and vim.lsp.get_client_by_id(server.client_id)
    if client then
      client:stop()
      vim.wait(2000, function()
        return vim.lsp.get_client_by_id(server.client_id) == nil
      end, 5)
      settle()
    end
  end
  --- A new file with `lines`, and a new server that has answered `first`
  --- for it. Everything open.
  local function fresh(first, lines)
    stop()
    files = files + 1
    vim.cmd("silent tabonly")
    vim.cmd("silent only")
    vim.cmd.edit(vim.fn.fnameescape(dir .. "/rebuild" .. files .. ".txt"))
    vim.api.nvim_buf_set_lines(0, 0, -1, false, lines or text)
    vim.cmd("silent write")
    vim.bo.shiftwidth = 2
    vim.cmd("normal! zx")
    buf = vim.api.nvim_get_current_buf()
    server = standin.new()
    server.ranges = standin.ranges(first)
    server.attach(buf)
    settle()
    vim.cmd("normal! zR")
  end
  --- The server answers `new` (0-based pairs), asked because of a change
  --- that moves no line.
  local function answer(new)
    server.ranges = standin.ranges(new)
    local asked = #server.asked()
    vim.api.nvim_buf_set_text(buf, 3, 0, 3, 0, { " " })
    vim.wait(2000, function()
      return #server.asked() > asked
    end, 5)
    settle()
  end

  -- the ranges move with their lines ---------------------------------------------------------

  fresh({ A, B, I })
  check("three folds to begin with", { known(), levels() }, { "1..3 5..9 6..8", all })
  --- The text as it was and the server's answer for it, with nothing to undo.
  local function reset()
    server.held = false
    server.ranges = standin.ranges({ A, B, I })
    local asked, undolevels = #server.asked(), vim.bo.undolevels
    vim.bo.undolevels = -1
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, text)
    vim.bo.undolevels = undolevels
    vim.wait(2000, function()
      return #server.asked() > asked
    end, 5)
    settle()
    vim.cmd("normal! zR")
    assert(
      known() == "1..3 5..9 6..8" and levels() == all,
      "the buffer was not put back: " .. known() .. " " .. levels()
    )
  end
  --- One edit with the answer held. The ranges are to be where their lines
  --- now are (or `want`, where the edit took one of those lines away), and
  --- Vim's folds before the answer the same as after it.
  local function edit(name, line, keys, want)
    reset()
    server.held = true
    local asked = #server.asked()
    vim.api.nvim_win_set_cursor(0, { line, 0 })
    if type(keys) == "function" then
      keys()
    else
      vim.cmd('silent execute "normal! ' .. keys .. '"')
    end
    -- (Vim's own account of the levels can be off after a join or an undo
    -- until it works every line out again: the plugin's levels are what is
    -- checked here, so it is made to)
    rebuild(vim.api.nvim_get_current_win(), 0, vim.api.nvim_buf_line_count(buf))
    local moved, before = known(), levels()
    server.ranges = standin.ranges(true_answer(buf))
    vim.wait(2000, function()
      return #server.asked() > asked
    end, 5)
    server.release()
    settle()
    if want then
      check(name, moved, want)
    else
      check(name, { moved, before }, { spans(found(buf)), levels() })
    end
  end
  -- a line opened below, above, inside
  edit("o on a fold's first line", 1, "onew\\<Esc>")
  edit("o on a fold's last line", 3, "onew\\<Esc>")
  edit("o inside a fold", 7, "onew\\<Esc>")
  edit("O on a fold's first line", 5, "Onew\\<Esc>")
  edit("O on the first line of the buffer", 1, "Onew\\<Esc>")
  edit("o on the last line of the buffer", 9, "onew\\<Esc>")
  -- Enter: the line it is pressed in stays where it is
  edit("Enter at the end of a fold's first line", 5, "A\\<CR>new\\<Esc>")
  edit("Enter at the end of a fold's last line", 8, "A\\<CR>new\\<Esc>")
  edit("Enter at the end of the buffer", 9, "A\\<CR>new\\<Esc>")
  edit("Enter in the middle of a line inside a fold", 2, "A\\<Left>\\<CR>\\<Esc>")
  edit("Enter at the start of a fold's first line", 5, "I\\<CR>\\<Esc>")
  edit("Enter after the indentation of a fold's first line: the line goes down", 6, "I\\<CR>\\<Esc>")
  -- lines joined
  edit("J on the line above a fold", 4, "J")
  edit("J on a fold's last line", 3, "J")
  edit("J on a fold's first line, taking in the next fold's: both start there", 5, "J", "1..3 5..8 5..7")
  edit("J inside a fold", 7, "J", "1..3 5..8 6..7")
  -- lines deleted, pasted, moved, replaced
  edit("dd between two folds", 4, "dd")
  edit("dd inside a fold", 7, "dd", "1..3 5..8 6..7")
  edit("a line opened between two folds with nothing between them", 4, "ddkonew\\<Esc>")
  edit("Enter after a fold's last line, the next fold right below", 4, "ddkA\\<CR>new\\<Esc>")
  edit("yyp between two folds", 4, "yyp")
  edit("a line pasted inside a fold", 4, "yy6Gp")
  edit("two lines pasted above a fold", 2, "yy4G2P")
  edit("a line moved to the top", 4, function()
    vim.cmd("4move 0")
  end)
  edit("a line moved to the bottom", 4, function()
    vim.cmd("4move $")
  end)
  edit("a line set above everything", 1, function()
    vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "top" })
  end)
  edit("a line set below everything", 1, function()
    vim.api.nvim_buf_set_lines(buf, -1, -1, false, { "end" })
  end)
  edit("one line replaced by two", 1, function()
    vim.api.nvim_buf_set_lines(buf, 3, 4, false, { "p", "q" })
  end)
  edit("a line changed in place", 2, "ccnew\\<Esc>")
  edit("a line shifted right", 2, ">>")
  -- undone
  edit("a line opened and undone", 1, "onew\\<Esc>u")
  edit("a line deleted and undone", 4, "ddu")
  edit("a line deleted, undone and deleted again", 4, "ddu\\<C-r>")
  -- an edit that takes a range's first or last line: it starts where the
  -- text after the gap now is, ends before the gap, or is gone
  edit("dd on a fold's last line, the buffer's last: it ends a line sooner", 9, "dd", "1..3 5..8 6..8")
  edit("dd on a fold's first line: it starts on the next", 1, "dd", "1..2 4..8 5..7")
  edit("a fold left with one line is no range", 2, "dj", "3..7 4..6")
  edit("a fold deleted whole is no range", 1, "3dd", "2..6 3..5")
  edit("from the indentation of a line to the first line of the next fold", 2, "lv2jd", "2..6 3..5")
  edit(
    "from the end of a fold's first line through the next fold's: what is left starts there",
    1,
    "$v4jd",
    "1..4 1..3"
  )

  -- a closed fold through an undo and the answer that follows
  reset()
  folds.close_exact(6, 8)
  server.held = true
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  vim.cmd('silent execute "normal! ddu"')
  vim.wait(2000, function()
    return server.waiting > 0
  end, 5)
  server.release()
  settle()
  check("a fold closed below a line deleted and put back is closed after the answer", {
    closed(),
    levels(),
  }, { "6..8", all })
  vim.cmd("normal! zR")

  -- an edit before the server's first answer: there is nothing to move yet
  fresh({})
  server.held = true
  server.ranges = standin.ranges({ { 1, 2 }, { 5, 8 }, { 6, 7 } })
  vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "// above" })
  vim.wait(2000, function()
    return server.waiting > 0
  end, 5)
  check("a line added before any answer has come: no server folds yet", known(), "none")
  server.release()
  settle()
  check("and then the answer's", { known(), levels() }, { "2..4 6..10 7..9", "0" .. all })
  server.held = false

  -- many edits, one after another, with every answer held: lines set,
  -- opened, split off with Enter and deleted, anywhere but on a marked line
  reset()
  server.held = true
  math.randomseed(20261120)
  local wrong, steps = {}, 150
  for step = 1, steps do
    local count = vim.api.nvim_buf_line_count(buf)
    local line = math.random(1, count)
    local kind = math.random(1, 4)
    local what
    if kind == 1 then
      local row = math.random(0, count)
      what = "a line set at row " .. row
      vim.api.nvim_buf_set_lines(buf, row, row, false, { "// set " .. step })
    elseif kind == 2 then
      what = "o on line " .. line
      vim.api.nvim_win_set_cursor(0, { line, 0 })
      vim.cmd('silent execute "normal! o// opened ' .. step .. '\\<Esc>"')
    elseif kind == 3 then
      what = "Enter at the end of line " .. line
      vim.api.nvim_win_set_cursor(0, { line, 0 })
      vim.cmd('silent execute "normal! A\\<CR>// entered ' .. step .. '\\<Esc>"')
    else
      local marked = false
      for _, mark in ipairs(marks) do
        local content = vim.api.nvim_buf_get_lines(buf, line - 1, line, false)[1]
        marked = marked or content:find(mark[1], 1, true) ~= nil or content:find(mark[2], 1, true) ~= nil
      end
      if not marked then
        what = "line " .. line .. " deleted"
        vim.api.nvim_buf_set_lines(buf, line - 1, line, false, {})
      end
    end
    if what and known() ~= spans(found(buf)) then
      wrong[#wrong + 1] = ("step %d, %s: %s (want %s)"):format(step, what, known(), spans(found(buf)))
    end
  end
  rebuild(vim.api.nvim_get_current_win(), 0, vim.api.nvim_buf_line_count(buf))
  local before = levels()
  server.drop()
  server.held = false
  settle()
  answer(true_answer(buf))
  check(steps .. " edits in a row, no answer in between: the ranges are where their lines are", {
    #wrong,
    wrong[1],
    #found(buf),
    known(),
  }, { 0, nil, 3, spans(found(buf)) })
  check("and Vim's folds were already what the answer then says", before, levels())

  -- a shared line stays with the fold that was given it ---------------------------------------------

  fresh({ { 0, 1 }, { 2, 3 } }, { "if x {", "  a", "} else {", "  b", "}" })
  check("an if and its else share a line, and are a chain", known(), "1..5 1..3 3..5")
  vim.api.nvim_win_set_cursor(0, { 4, 0 })
  ranges.toggle()
  check("folding the else gives it that line", closed(), "3..5")
  server.held = true
  vim.api.nvim_buf_set_lines(buf, 0, 0, false, { "// above" })
  check("a line added above: the closed fold moves down with its lines", closed(), "4..6")
  server.ranges = standin.ranges({ { 1, 2 }, { 3, 4 } })
  vim.wait(2000, function()
    return server.waiting > 0
  end, 5)
  server.release()
  settle()
  check("and after the answer the else still has the shared line", { known(), closed() }, { "2..6 2..4 4..6", "4..6" })
  server.held = false

  -- the rebuild, with Neovim's own function for it, without it, and with it failing -----------------

  local private = vim._foldupdate
  local function rebuilds(how)
    local function name(text_)
      return how == "" and text_ or (text_ .. " (" .. how .. ")")
    end
    local typed ---@type fun()? run from inside Insert or Replace mode by <F9>
    vim.keymap.set("i", "<F9>", function()
      if typed then
        typed()
      end
    end)
    --- Type `keys`, as `:normal` does.
    local function type_keys(keys, during)
      typed = during
      vim.cmd('silent execute "normal ' .. keys .. '"')
      typed = nil
      settle()
    end
    --- From inside typing: wait until the server has been asked and its
    --- answer has been handled.
    local function answered()
      local asked = #server.asked()
      vim.wait(2000, function()
        return #server.asked() > asked
      end, 5)
      vim.wait(60, function()
        return false
      end)
    end

    -- what was closed stays closed, and nothing else closes
    fresh({ A })
    folds.close_exact(1, 3)
    answer({ A, B, I })
    check(
      name("folds that appear while another is closed are open, and Vim holds them"),
      { closed(), levels() },
      { "1..3", all }
    )
    fresh({ A, B, I })
    folds.close_exact(6, 8)
    answer({ A, I })
    check(
      name("a closed fold whose parent goes is still closed"),
      { known(), closed(), levels() },
      { "1..3 6..8", "6..8", "111001110" }
    )
    fresh({ A, B, I })
    folds.close_exact(5, 9)
    answer({ A, B })
    check(name("a closed fold whose child goes is still closed"), { closed(), levels() }, { "5..9", "111011111" })
    fresh({ A, B, I })
    folds.close_exact(6, 8)
    answer({ A, B })
    check(
      name("a closed fold the server no longer has: nothing is closed in its place"),
      { closed(), levels() },
      { "", "111011111" }
    )

    -- a fold that is new inside a closed fold: Vim makes it closed, and
    -- nobody asked for that
    fresh({ A, B })
    folds.close_exact(5, 9)
    answer({ A, B, I })
    local shut = closed()
    vim.cmd("5foldopen")
    check(name("a fold that appears inside a closed fold is open when that one is opened"), {
      shut,
      closed(),
      levels(),
    }, { "5..9", "", all })
    fresh({ A, B, I })
    folds.close_exact(6, 8)
    folds.close_exact(5, 9)
    answer({ A, B, I, { 6, 6 } })
    vim.cmd("5foldopen")
    check(name("what was closed inside a closed fold is still closed inside it"), closed(), "6..8")
    -- at fold level 0 every fold is to be closed (`zM`): a new one is left so
    fresh({ A, B })
    vim.cmd("normal! zM")
    answer({ A, B, I })
    vim.cmd("5foldopen")
    check(name("at fold level 0 a fold that appears inside a closed fold stays closed, with the rest"), {
      vim.wo.foldlevel,
      closed(),
    }, { 0, "1..3 6..8" })
    -- the same from another window: typing a block into a function that
    -- is closed in the first
    fresh({ A, B })
    folds.close_exact(5, 9)
    local closed_in = vim.api.nvim_get_current_win()
    vim.cmd("split")
    vim.cmd("normal! zR")
    server.ranges = standin.ranges({ A, { 4, 10 }, { 5, 6 }, { 7, 8 } })
    local typed_asked = #server.asked()
    vim.cmd('silent execute "normal 5Goif c {\\<CR>w\\<CR>}\\<Esc>"')
    vim.wait(2000, function()
      return #server.asked() > typed_asked
    end, 5)
    settle()
    local outer = closed(closed_in)
    vim.api.nvim_win_call(closed_in, function()
      vim.cmd("5foldopen")
    end)
    check(name("a block typed into a function that is closed in another window is open there"), {
      outer,
      closed(closed_in),
    }, { "5..12", "" })
    vim.cmd("only")

    -- every window showing the buffer, each with its own closed folds
    fresh({ A })
    folds.close_exact(1, 3)
    local first = vim.api.nvim_get_current_win()
    vim.cmd("split")
    local second = vim.api.nvim_get_current_win()
    vim.cmd("normal! zR")
    vim.cmd("split")
    local own = vim.api.nvim_get_current_win()
    vim.cmd("setlocal foldmethod=indent")
    local indented = levels(own)
    vim.cmd("tab split")
    local elsewhere = vim.api.nvim_get_current_win()
    vim.cmd("setlocal foldmethod=expr")
    vim.cmd("1foldclose")
    vim.cmd("tabprevious")
    vim.api.nvim_set_current_win(first)
    local layout = { vim.fn.tabpagenr(), vim.api.nvim_get_current_win(), vim.api.nvim_win_get_cursor(elsewhere) }
    local options_set = {} ---@type string[] the options seen set, by name
    local watch = vim.api.nvim_create_autocmd("OptionSet", {
      callback = function(ev)
        -- (a later Neovim says 'modified' itself, a moment after a text
        -- changes: the suite's own change. Cleared, or said by an earlier
        -- Neovim, it was set by somebody, and counts)
        local neovims = ev.match == "modified" and vim.v.option_new == true and vim.fn.has("nvim-0.13") == 1
        if not neovims then
          options_set[#options_set + 1] = ev.match
        end
      end,
    })
    answer({ A, B, I })
    vim.api.nvim_del_autocmd(watch)
    check(name("a second window gets the folds, with nothing closed in it"), {
      closed(first),
      closed(second),
      levels(second),
    }, { "1..3", "", all })
    check(name("so does a window in another tab page, with its own fold closed"), {
      closed(elsewhere),
      levels(elsewhere),
    }, { "1..3", all })
    check(name("without leaving this tab page or window, or moving that one's cursor"), {
      vim.fn.tabpagenr(),
      vim.api.nvim_get_current_win(),
      vim.api.nvim_win_get_cursor(elsewhere),
    }, layout)
    check(name("a window that folds the buffer another way is left to it"), {
      vim.wo[own].foldmethod,
      levels(own),
    }, { "indent", indented })
    check(name("no option is seen to be set by any of it"), options_set, {})

    -- typing: Vim rebuilds no folds until it ends
    fresh({ A })
    folds.close_exact(1, 3)
    server.ranges = standin.ranges({ A, B, I })
    local during = {}
    type_keys("Go// end\\<F9>\\<Esc>", function()
      answered()
      during = { vim.api.nvim_get_mode().mode, known(), levels() }
    end)
    check(
      name("an answer that comes while typing is known at once, and Vim's folds wait"),
      during,
      { "i", "1..3 5..9 6..8", "1110000000" }
    )
    check(
      name("with <Esc> they are rebuilt: the new folds open, the closed one closed"),
      { closed(), levels() },
      { "1..3", all_and_a_line }
    )
    fresh({ A })
    folds.close_exact(1, 3)
    server.ranges = standin.ranges({ A, B, I })
    type_keys("Go// end\\<F9>\\<C-c>", answered)
    check(name("typing ended with CTRL-C"), { closed(), levels() }, { "1..3", all_and_a_line })
    fresh({ A })
    server.ranges = standin.ranges({ A, B, I })
    _G.crease_test_seen = nil
    type_keys("Go// end\\<F9>\\<C-o>:lua _G.crease_test_seen = vim.fn.foldlevel(7)\\<CR>\\<Esc>", answered)
    check(
      name("typing interrupted with CTRL-O: the folds are rebuilt there and then"),
      { _G.crease_test_seen, levels() },
      { 2, all_and_a_line }
    )

    -- folding switched off in a window
    fresh({ A })
    folds.close_exact(1, 3)
    vim.cmd("setlocal nofoldenable")
    answer({ A, B, I })
    local off = { vim.wo.foldenable, vim.fn.foldclosed(1), vim.fn.foldclosed(5) }
    vim.cmd("setlocal foldenable")
    check(
      name("with folding switched off, the rebuild leaves it off and closes nothing for when it is on again"),
      { off, closed(), levels() },
      { { false, -1, -1 }, "1..3", all }
    )
    fresh({ A })
    server.ranges = standin.ranges({ A, B, I })
    during = {}
    type_keys("GR}\\<F9>\\<Esc>", function()
      answered()
      during = { vim.api.nvim_get_mode().mode, levels() }
    end)
    check(name("Replace mode is typing too"), { during, levels() }, { { "R", "111000000" }, all })

    fresh({ A })
    server.ranges = standin.ranges({ A, B, I })
    type_keys("Go// end\\<F9>\\<Insert>x\\<Esc>", answered)
    check(name("from Insert to Replace mode is still typing: the rebuild comes when it ends"), levels(), all_and_a_line)

    -- two answers while typing
    fresh({ A })
    type_keys("Go// end\\<F9>\\<Esc>", function()
      server.ranges = standin.ranges({ A, B })
      answered()
      server.ranges = standin.ranges({ A, B, I })
      vim.api.nvim_buf_set_text(buf, 3, 0, 3, 0, { " " })
      answered()
    end)
    check(name("of two answers while typing, the later one is what Vim holds"), levels(), all_and_a_line)

    -- typing in another buffer's window
    fresh({ A })
    local watched, watched_server = buf, server
    vim.cmd("new")
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "elsewhere" })
    local watching = vim.fn.bufwinid(watched)
    watched_server.ranges = standin.ranges({ A, B, I })
    type_keys("Atyped\\<F9>\\<Esc>", function()
      local asked = #watched_server.asked()
      vim.api.nvim_buf_set_text(watched, 3, 0, 3, 0, { " " })
      vim.wait(2000, function()
        return #watched_server.asked() > asked
      end, 5)
      vim.wait(60, function()
        return false
      end)
      during = { known(watched), levels(watching) }
    end)
    check(
      name("an answer for one buffer while typing in another waits for that typing to end"),
      { during, levels(watching) },
      { { "1..3 5..9 6..8", "111000000" }, all }
    )
    -- (Neovim 0.11 says such a change with the current buffer for the
    -- event's own: the buffer asked about is the document the server was
    -- told of. Said here as 0.11 says it, on any Neovim.)
    local asked_before = #watched_server.asked()
    vim.api.nvim_exec_autocmds("LspNotify", {
      modeline = false,
      data = {
        client_id = watched_server.client_id,
        method = "textDocument/didChange",
        params = { textDocument = { uri = vim.uri_from_bufnr(watched) } },
      },
    })
    vim.wait(2000, function()
      return #watched_server.asked() > asked_before
    end, 5)
    check(name("told of a change by an event that names another buffer, the server is asked about the document's"), {
      vim.api.nvim_get_current_buf() ~= watched,
      vim.tbl_map(function(request)
        return request.params.textDocument.uri
      end, vim.list_slice(watched_server.asked(), asked_before + 1)),
    }, { true, { vim.uri_from_bufnr(watched) } })
    vim.cmd("bwipeout!")

    -- a first answer while typing: what follows it waits as well
    stop()
    files = files + 1
    vim.cmd("silent only")
    vim.cmd.edit(vim.fn.fnameescape(dir .. "/rebuild" .. files .. ".txt"))
    vim.api.nvim_buf_set_lines(0, 0, -1, false, { "import (", "  x", ") // a", "", "fn b() {", "  y", "} // b" })
    vim.cmd("silent write")
    buf = vim.api.nvim_get_current_buf()
    vim.cmd("normal! zR")
    server = standin.new()
    server.ranges = standin.ranges({ { 0, 1, "imports" }, { 4, 5 } })
    server.held = true
    server.attach(buf)
    server.release(1) -- the answer to `initialize`
    vim.wait(2000, function()
      return server.waiting > 0
    end, 5)
    settle()
    vim.cmd("new")
    rebuilt = {}
    local file_window = vim.fn.bufwinid(buf)
    type_keys("Atyped\\<F9>\\<Esc>", function()
      server.release()
      vim.wait(60, function()
        return false
      end)
      server.release()
      vim.wait(60, function()
        return false
      end)
      during = { known(buf), vim.deepcopy(rebuilt), closed(file_window), ranges.ranges(buf), ranges.kind(buf, 1, 3) }
    end)
    check(
      name("a first answer while typing folds nothing yet: no rebuild announced, no imports closed"),
      during,
      { "none", {}, "" }
    )
    check(
      name("once typing ends the folds are Vim's, the rebuild is announced and the imports close"),
      { levels(file_window), rebuilt, closed(file_window) },
      { "1110111", { buf }, "1..3" }
    )
    server.held = false
    vim.cmd("bwipeout!")

    -- a first answer while typing, with a fold closed, and the typing goes
    -- on: what is closed afterwards is that fold, where its lines now are
    fresh({})
    check(name("(a fold by indentation, closed before any answer)"), folds.close_exact(6, 8), true)
    local more = string.rep("\\<CR>// more", 5)
    type_keys("ggO// new\\<F9>" .. more .. "\\<Esc>", function()
      server.ranges = standin.ranges({ { 1, 2 }, { 5, 8 }, { 6, 7 } })
      answered()
    end)
    check(name("a first answer while typing, with a fold closed and more typed after it"), {
      known(),
      closed(),
    }, { "7..9 11..15 12..14", "12..14" })

    -- a first answer while typing, and then the server has nothing after all
    fresh({})
    rebuilt = {}
    type_keys("Go// end\\<F9>\\<Esc>", function()
      server.ranges = standin.ranges({ A, B, I })
      answered()
      server.ranges = {}
      vim.api.nvim_buf_set_text(buf, 3, 0, 3, 0, { " " })
      answered()
    end)
    check(name("a first answer taken back before the typing ended folds nothing"), {
      known(),
      rebuilt,
      levels(),
    }, { "none", {}, "0100012100" })

    -- a first answer while typing, and then the server leaves
    fresh({})
    local brief = server
    brief.ranges = standin.ranges({ A, B, I })
    rebuilt = {}
    type_keys("Go// end\\<F9>\\<Esc>", function()
      answered()
      during = { known() }
      vim.lsp.get_client_by_id(brief.client_id):stop()
      vim.wait(2000, function()
        return vim.lsp.get_client_by_id(brief.client_id) == nil
      end, 5)
      vim.wait(60, function()
        return false
      end)
    end)
    check(name("a server that gives its first answer and leaves, all while typing, leaves nothing behind"), {
      during,
      known(),
      rebuilt,
      levels(),
    }, { { "none" }, "none", {}, "0100012100" })

    -- the server leaves while typing
    fresh({ A, B, I })
    local leaving = server
    type_keys("Go// end\\<F9>\\<Esc>", function()
      vim.lsp.get_client_by_id(leaving.client_id):stop()
      vim.wait(2000, function()
        return vim.lsp.get_client_by_id(leaving.client_id) == nil
      end, 5)
      vim.wait(60, function()
        return false
      end)
      during = { known(), levels() }
    end)
    check(
      name("a server that leaves while typing: the other sources fold the buffer once typing ends"),
      { during, known(), levels() },
      { { "none", all .. "0" }, "none", "0100012100" }
    )
    vim.keymap.del("i", "<F9>")
  end

  local calls = 0
  vim._foldupdate = function(...)
    calls = calls + 1
    return private(...)
  end
  rebuilds("")
  check("(Neovim's own function did the rebuilding)", calls > 20, true)
  -- (CREASE_TEST_QUICK: once is enough for a run that only wants to know
  -- whether anything fails at all)
  if not vim.env.CREASE_TEST_QUICK then
    vim._foldupdate = nil
    rebuilds("without Neovim's private function")
    vim._foldupdate = function()
      error("not what it used to be")
    end
    rebuilds("with Neovim's private function failing")
  end
  vim._foldupdate = private

  -- server folds switched off: Vim is told at once ----------------------------------------------------

  fresh({ A, B, I })
  check("a buffer folded by its server", levels(), all)
  require("crease").setup({ sources = { lsp = false } })
  check("with server folds switched off it folds by the other sources at once", {
    known(),
    levels(),
  }, { "none", "010001210" })
  require("crease").setup()
  settle()
  check("and by its server again when they are switched back on", levels(), all)
  stop()
end, 100000) -- (a long suite: it takes some forty seconds, and more on a busy machine)
