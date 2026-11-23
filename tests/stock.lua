-- The keys as setup() maps them, typed, in a session of its own. Off a
-- closed fold each of them is to be the key itself: what it leaves is
-- held against what the key leaves with no key mapped. On a closed fold
-- they are the caret's and the fold commands'.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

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
        vim.cmd("silent! %%bwipeout!")
        vim.fn.writefile({ "one two three", "four five", "", "six", "top", "    a", "    b", "end" }, "plain.txt")
        vim.cmd.edit("plain.txt")
        vim.cmd("normal! zR")
        vim.cmd("normal! 6Gzc")
        vim.api.nvim_win_set_cursor(0, { lnum, col })
        for _, reg in ipairs({ "a", '"', "-" }) do
          vim.fn.setreg(reg, "")
        end
      end
      function State()
        local c = vim.api.nvim_win_get_cursor(0)
        return table.concat({
          vim.api.nvim_get_mode().mode,
          c[1] .. ":" .. c[2],
          table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "|"),
          vim.fn.foldclosed(6),
          vim.fn.getreg('"'),
          vim.fn.getreg("a"),
          vim.fn.getreg("-"),
        }, " ~ ")
      end
      -- a file the stand-in server folds: a signature over three lines,
      -- and an if with its else
      function Folded()
        vim.cmd("silent! %%bwipeout!")
        local standin = dofile(Here .. "/server.lua")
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
        return { c[1] .. ":" .. c[2], table.concat(seen, " "), st and st.cell or 0, vim.api.nvim_get_mode().mode }
      end
    ]]):format(here),
  })
  local function typed(keys)
    session.lua("vim.api.nvim_input(...)", keys)
    session.lua("return 1") -- (answered when what was typed has been run)
  end
  --- What is left after the keys, typed from a place in the open text; as
  --- a macro, where a key that fails is to stop what follows it.
  local function left(lnum, col, keys, macro)
    typed("<Esc>")
    session.lua("Plain(...)", lnum, col)
    if macro then
      session.lua("vim.fn.setreg('q', vim.api.nvim_replace_termcodes(..., true, true, true))", keys)
      keys = "@q"
    end
    typed(keys)
    return session.lua("return State()")
  end

  -- Off a closed fold: each key, plain, counted, and in a macro where it
  -- may fail, from the start, the middle and the end of a line.
  local motions = { "h", "l", "<Left>", "<Right>", "<BS>", "<Space>", "0", "^", "_", "<Bar>", "$", "<Home>", "<End>" }
  vim.list_extend(motions, { "w", "b", "e", "ge", "W", "B", "E", "gE" })
  local cases = {}
  for _, key in ipairs(motions) do
    for _, at in ipairs({ { 1, 0 }, { 1, 4 }, { 2, 8 }, { 4, 2 } }) do
      cases[#cases + 1] = { at[1], at[2], key }
      cases[#cases + 1] = { at[1], at[2], key .. "x", true }
    end
    if key ~= "0" then -- (after a count, 0 is one more digit of it)
      cases[#cases + 1] = { 1, 4, "3" .. key }
    end
  end
  for _, keys in ipairs({ "x", "3x", "X", "2X", "rZ", "3rZ", '"ax', "x.", "xu", "xj.", "vld", "vey", "r<Esc>x" }) do
    for _, at in ipairs({ { 1, 4 }, { 2, 8 }, { 3, 0 } }) do
      cases[#cases + 1] = { at[1], at[2], keys }
    end
  end
  local function all(mapped)
    session.lua("Setup(...)", mapped)
    local seen = {}
    for i, case in ipairs(cases) do
      seen[i] = left(case[1], case[2], case[3], case[4])
    end
    return seen
  end
  local own, through = all(false), all(true)
  local differs = {}
  for i, case in ipairs(cases) do
    if own[i] ~= through[i] then
      differs[#differs + 1] = ("%s%s at %d:%d: %s, the key itself %s"):format(
        case[4] and "a macro of " or "",
        case[3],
        case[1],
        case[2],
        through[i],
        own[i]
      )
    end
  end
  check(
    "the cases tried: every key at four places, plain and in a macro, and counted; thirteen edits at three",
    #cases,
    21 * 9 - 1 + 13 * 3
  )
  local function of(lnum, col, keys, macro)
    for i, case in ipairs(cases) do
      if case[1] == lnum and case[2] == col and case[3] == keys and (case[4] or false) == (macro or false) then
        return (own[i]:gsub(" ~ one two three|four five||six|top|    a|    b|end", " ~ (the text)"))
      end
    end
  end
  check("the key itself, to see that the cases tell something: l moves, 3w goes three words, $ ends the line", {
    of(1, 4, "l"),
    of(1, 4, "3w"),
    of(1, 4, "$"),
  }, { "n ~ 1:5 ~ (the text) ~ 6 ~  ~  ~ ", "n ~ 2:5 ~ (the text) ~ 6 ~  ~  ~ ", "n ~ 1:12 ~ (the text) ~ 6 ~  ~  ~ " })
  check("and a key that fails stops its macro: after l at a line's end, and h at its start, the x is not run", {
    of(2, 8, "lx", true),
    of(1, 0, "hx", true),
  }, { "n ~ 2:8 ~ (the text) ~ 6 ~  ~  ~ ", "n ~ 1:0 ~ (the text) ~ 6 ~  ~  ~ " })
  check("off a closed fold every default key leaves what the key itself leaves", differs, {})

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
  session.lua("vim.cmd('messages clear')")
  session.stop()
end)
