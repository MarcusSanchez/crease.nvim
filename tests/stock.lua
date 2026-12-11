-- The keys as setup() maps them, typed, in a session of its own. Off a
-- closed fold each of them is to be the key itself: what it leaves is
-- held against what the key leaves with no key mapped. On a closed fold
-- they are the caret's and the fold commands'.
--
-- "No key mapped" is the plugin set up with `keys = false`, not a bare
-- Vim: both sessions have the plugin's 'foldopen', its watch on the keys
-- and its autocommands. What is shown is the part the mappings have.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")

lib.run(function(t)
  local check = t.check
  local session = lib.child({
    init = ([[
      Here = %q
      vim.o.shiftwidth = 4
      function Setup(mapped)
        require("crease").setup(mapped and {} or { keys = false })
      end
      -- open text, and a closed fold well away from it
      function Plain(lnum, col)
        vim.cmd("silent %%bwipeout!")
        vim.fn.writefile({
          "one two three",
          "four five",
          "",
          "six",
          "top",
          "    a",
          "    b",
          "end",
          "",
          "tail one",
          "tail two words",
        }, "plain.txt")
        vim.cmd.edit("plain.txt")
        vim.cmd("normal! zR")
        vim.cmd("normal! 6Gzc")
        -- (an operator of Vim's own, so that the last one is the same in
        -- every case; then nothing in the registers, no function for an
        -- operator, no message)
        vim.cmd("normal! yl")
        vim.api.nvim_win_set_cursor(0, { lnum, col })
        for _, reg in ipairs({ "a", '"', "-", "0", "1" }) do
          vim.fn.setreg(reg, "")
        end
        vim.o.operatorfunc = ""
        vim.cmd("messages clear")
      end
      function State()
        local c = vim.fn.getcurpos()
        return {
          table.concat({
            vim.api.nvim_get_mode().mode,
            c[2] .. ":" .. (c[3] - 1) .. " heading for " .. c[5],
            table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "|"),
            vim.fn.foldclosed(6),
            vim.fn.getreg('"'),
            vim.fn.getreg("a"),
            vim.fn.getreg("-"),
            vim.fn.getreg("0"),
            vim.fn.getreg("1"),
            -- (how long ago a change was made is Vim's to say, and one run
            -- says a second more than the other)
            (vim.trim(vim.fn.execute("messages")):gsub("%%d+ seconds? ago", "now")),
          }, " ~ "),
          -- what an operator leaves behind
          vim.o.operatorfunc .. " ~ " .. vim.v.operator,
        }
      end
      function Mapped()
        local keys = {}
        for _, m in ipairs(vim.api.nvim_get_keymap("n")) do
          if (m.desc or ""):find("^crease: ") then
            keys[#keys + 1] = m.lhs
          end
        end
        table.sort(keys)
        return table.concat(keys, " ")
      end
      -- a file the stand-in server folds: a signature over three lines,
      -- and an if with its else
      function Folded()
        vim.cmd("silent %%bwipeout!")
        local standin = dofile(Here .. "/helpers/server.lua")
        Server = Server or standin.new()
        Server.ranges = standin.ranges({ { 0, 2 }, { 3, 9 }, { 4, 5 }, { 6, 7 } })
        vim.fn.writefile({
          "func h(",
          "\ta int,",
          "\tb int,",
          ") (int, error) {",
          "\tif a > b {",
          "\t\treturn a, nil",
          "\t} else {",
          "\t\treturn b, nil",
          "\t}",
          "}",
          "after",
        }, "folded.txt")
        vim.cmd.edit("folded.txt")
        Server.attach(vim.api.nvim_get_current_buf())
        vim.wait(2000, function()
          return require("crease.ranges").has(0)
        end, 5)
        vim.cmd("normal! zR")
        vim.cmd("messages clear")
      end
      function Closed()
        local c, seen = vim.api.nvim_win_get_cursor(0), {}
        local line, last = 1, vim.fn.line("$")
        while line <= last do
          local s = vim.fn.foldclosed(line)
          if s ~= -1 then
            seen[#seen + 1] = s .. ".." .. vim.fn.foldclosedend(line)
            line = vim.fn.foldclosedend(line) + 1
          else
            line = line + 1
          end
        end
        local st = require("crease.caret").state(vim.api.nvim_get_current_win())
        local said = vim.trim(vim.fn.execute("messages")):gsub("%%d+ seconds? ago", "now")
        -- (anything said is one thing more than is expected)
        return {
          c[1] .. ":" .. c[2],
          table.concat(seen, " "),
          st and st.cell or 0,
          vim.api.nvim_get_mode().mode,
          said ~= "" and said or nil,
        }
      end
    ]]):format(here),
  })
  local typed = session.typed
  --- What is left after the keys, typed from a place in the open text; as
  --- a macro, where a key that fails is to stop what follows it.
  local function left(lnum, col, keys, macro)
    typed("<Esc>")
    session.lua("Plain(...)", lnum, col)
    if macro then
      session.lua("vim.fn.setreg('q', vim.api.nvim_replace_termcodes(..., true, true, true))", keys)
      keys = "@q"
    end
    local ok, waits = pcall(typed, keys)
    if not ok then
      return { waits, "" } -- (left waiting for more: that is what the keys left)
    end
    return session.lua("return State()")
  end

  -- Off a closed fold: each key, plain, counted, and in a macro where it
  -- may fail, from the start, the middle and the end of a line and of the
  -- buffer.
  local motions = { "h", "l", "<Left>", "<Right>", "<BS>", "<Space>", "0", "^", "_", "<Bar>", "$", "<Home>", "<End>" }
  vim.list_extend(motions, { "w", "b", "e", "ge", "W", "B", "E", "gE" })
  local cases = {}
  for _, key in ipairs(motions) do
    for _, at in ipairs({ { 1, 0 }, { 1, 4 }, { 2, 8 }, { 4, 2 }, { 11, 13 } }) do
      cases[#cases + 1] = { at[1], at[2], key }
      cases[#cases + 1] = { at[1], at[2], key .. "x", true }
    end
    if key ~= "0" then -- (after a count, 0 is one more digit of it)
      cases[#cases + 1] = { 1, 4, "3" .. key }
      -- counted, where the count may be more than there is to go
      for _, at in ipairs({ { 1, 0 }, { 2, 8 }, { 11, 13 } }) do
        cases[#cases + 1] = { at[1], at[2], "2" .. key }
        cases[#cases + 1] = { at[1], at[2], "2" .. key .. "x", true }
      end
    end
  end
  local edits = { "x", "3x", "X", "2X", "rZ", "3rZ", '"ax', "x.", "xu", "xj.", "vld", "vey", "r<Esc>x" }
  -- registers named otherwise, a counted v, and r with what Vim reads
  -- after it: a character by its number, and a digraph
  vim.list_extend(edits, { '"_x', '"Ax', '""x', '""3x', "vllyj3vd", "vly1vd", "r<C-v>065", "r<C-k>e:", "rZ." })
  -- and a counted key after Insert mode's CTRL-O, where it may fail
  edits[#edits + 1] = "i<C-o>2bZ<Esc>"
  for _, keys in ipairs(edits) do
    for _, at in ipairs({ { 1, 4 }, { 2, 8 }, { 3, 0 } }) do
      cases[#cases + 1] = { at[1], at[2], keys }
    end
  end
  -- (an r for more characters than the line has left is refused)
  cases[#cases + 1] = { 1, 4, "3rZx", true }
  cases[#cases + 1] = { 2, 8, "3rZx", true }
  local function all(mapped)
    session.lua("Setup(...)", mapped)
    local seen = {}
    for i, case in ipairs(cases) do
      seen[i] = left(case[1], case[2], case[3], case[4])
    end
    return seen, session.lua("return Mapped()")
  end
  local own, none = all(false)
  local through, mapped = all(true)
  check("the keys the session maps: none of them for the key itself, the twenty-nine else", { none, mapped }, {
    "",
    "  $ 0 <BS> <End> <Home> <Left> <Right> B E W X ^ _ b e gE ge h l r v w x zA zC za zc |", -- (Space first)
  })
  -- What is known to differ, and is held apart: an x or an X leaves the
  -- plugin's function for an operator behind (it is how `.` on a fold
  -- line takes one character and not the fold), and with the unnamed
  -- register named (`""x`) writes the small-delete register.
  local function edits_by_x(keys)
    return keys:find("[xX]") ~= nil
  end
  local differs = {}
  for i, case in ipairs(cases) do
    local same = own[i][1] == through[i][1] and (edits_by_x(case[3]) or own[i][2] == through[i][2])
    if not same and not case[3]:find('""', 1, true) then
      differs[#differs + 1] = ("%s%s at %d:%d: %s ~ %s, the key itself %s ~ %s"):format(
        case[4] and "a macro of " or "",
        case[3],
        case[1],
        case[2],
        through[i][1],
        through[i][2],
        own[i][1],
        own[i][2]
      )
    end
  end
  check(
    "the cases tried: every key at five places, plain and in a macro, and counted at four; 23 edits at three, and two",
    #cases,
    21 * 10 + 20 * 7 + 23 * 3 + 2
  )
  local text = "one two three|four five||six|top|    a|    b|end||tail one|tail two words"
  local function of(seen, lnum, col, keys, macro, part)
    for i, case in ipairs(cases) do
      if case[1] == lnum and case[2] == col and case[3] == keys and (case[4] or false) == (macro or false) then
        return (seen[i][part or 1]:gsub(vim.pesc(text), "(the text)"))
      end
    end
  end
  check("the key itself, to see that the cases tell something: l moves, 3w goes three words, $ ends the line", {
    of(own, 1, 4, "l"),
    of(own, 1, 4, "3w"),
    of(own, 1, 4, "$"),
  }, {
    "n ~ 1:5 heading for 6 ~ (the text) ~ 6 ~  ~  ~  ~  ~  ~ ",
    "n ~ 2:5 heading for 6 ~ (the text) ~ 6 ~  ~  ~  ~  ~  ~ ",
    "n ~ 1:12 heading for 2147483647 ~ (the text) ~ 6 ~  ~  ~  ~  ~  ~ ",
  })
  check("and a key that fails stops its macro: l at a line's end, h at its start, 2b there, 2e at the buffer's end", {
    of(own, 2, 8, "lx", true),
    of(own, 1, 0, "hx", true),
    of(own, 1, 0, "2bx", true),
    of(own, 11, 13, "2ex", true),
    of(own, 2, 8, "3rZx", true),
  }, {
    "n ~ 2:8 heading for 9 ~ (the text) ~ 6 ~  ~  ~  ~  ~  ~ ",
    "n ~ 1:0 heading for 1 ~ (the text) ~ 6 ~  ~  ~  ~  ~  ~ ",
    "n ~ 1:0 heading for 1 ~ (the text) ~ 6 ~  ~  ~  ~  ~  ~ ",
    "n ~ 11:13 heading for 14 ~ (the text) ~ 6 ~  ~  ~  ~  ~  ~ ",
    "n ~ 2:8 heading for 9 ~ (the text) ~ 6 ~  ~  ~  ~  ~  ~ ",
  })
  check("off a closed fold every default key leaves what the key itself leaves", differs, {})
  check("known limit: after an x the function for an operator is the plugin's, and the last operator its own", {
    of(own, 1, 4, "x", false, 2),
    of(through, 1, 4, "x", false, 2),
  }, { " ~ d", "v:lua.require'crease.caret'.again ~ g@" })
  check('known limit: ""x writes the small-delete register, where the key itself writes register 0', {
    of(own, 1, 4, '""x'):match(" ~ 6 ~ .*$"),
    of(through, 1, 4, '""x'):match(" ~ 6 ~ .*$"),
  }, { " ~ 6 ~ t ~  ~  ~ t ~  ~ ", " ~ 6 ~ t ~  ~ t ~  ~  ~ " })
  check("a typed case that leaves Vim waiting is said, by its keys", {
    pcall(typed, "3"),
  }, { false, 'typed "3": Neovim waits for more' })

  -- On closed folds, with the keys as setup() maps them.
  session.lua("Setup(true)")
  local function folded(lnum, col, ...)
    typed("<Esc>")
    session.lua("Folded()")
    session.lua("vim.api.nvim_win_set_cursor(0, { ... })", lnum, col)
    for _, keys in ipairs({ ... }) do
      typed(keys)
    end
    return session.lua("return Closed()")
  end
  check("zc on the else: its branch, the shared line with it; again: the if and the else as one; a third: the body", {
    folded(8, 0, "zc")[2],
    folded(8, 0, "zc", "zc")[2],
    folded(8, 0, "zc", "zc", "zc")[2],
    folded(8, 0, "3zc")[2],
    folded(8, 0, "zC")[2],
  }, { "7..9", "5..9", "4..10", "4..10", "1..10" })
  check("za closes the region and opens it again; zA closes every region, and opens every level again", {
    folded(6, 0, "za")[2],
    folded(6, 0, "za", "za")[2],
    folded(6, 0, "zA")[2],
    folded(6, 0, "zA", "zA")[2],
  }, { "5..7", "", "1..10", "" })
  check("a fold closed by its key has the caret, on the first character of its line", folded(2, 0, "zc"), {
    "1:0",
    "1..4",
    1,
    "n",
  })
  -- the signature's fold line reads `func h( ... ) (int, error) {`
  check("on it: l, 3l, w, e, $ and 0 walk the line as it is drawn, the fold closed", {
    folded(2, 0, "zc", "l"),
    folded(2, 0, "zc", "3l"),
    folded(2, 0, "zc", "w"),
    folded(2, 0, "zc", "e"),
    folded(2, 0, "zc", "$"),
    folded(2, 0, "zc", "$", "0"),
    folded(2, 0, "zc", "<Right>", "<Right>", "<Left>"),
  }, {
    { "1:1", "1..4", 2, "n" },
    { "1:3", "1..4", 4, "n" },
    { "1:5", "1..4", 6, "n" },
    { "1:3", "1..4", 4, "n" },
    { "4:15", "1..4", 28, "n" },
    { "1:0", "1..4", 1, "n" },
    { "1:1", "1..4", 2, "n" },
  })
  check("with a count, $ and _ go to a line below the fold, as Vim's do", {
    folded(2, 0, "zc", "2$"),
    folded(2, 0, "zc", "3_"),
  }, { { "5:10", "1..4", 0, "n" }, { "6:2", "1..4", 0, "n" } })
  check("l from the `(` onto the dots opens the fold; w from there opens it and goes on inside", {
    folded(2, 0, "zc", "6l", "l"),
    folded(2, 0, "zc", "6l", "w"),
  }, { { "2:1", "", 0, "n" }, { "2:1", "", 0, "n" } })
  local function text(lnum, ...)
    folded(...)
    return session.lua("return vim.fn.getline(...)", lnum)
  end
  check("x, 2x, X and r change the character under the caret, the fold closed", {
    text(1, 2, 0, "zc", "x"),
    text(1, 2, 0, "zc", "2x"),
    text(1, 2, 0, "zc", "lX"),
    text(1, 2, 0, "zc", "rF"),
    folded(2, 0, "zc", "x")[2],
  }, { "unc h(", "nc h(", "unc h(", "Func h(", "1..4" })
  check("v on the fold line opens the fold to select from the caret, and it is closed again after", {
    folded(2, 0, "zc", "l", "v"),
    folded(2, 0, "zc", "l", "v", "<Esc>"),
  }, { { "1:1", "", 2, "v" }, { "1:1", "1..4", 2, "n" } }) -- (the caret's place is kept for when the fold closes)
  session.forget()
  session.stop()
end)
