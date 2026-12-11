-- The keys of someone who has remapped much, for the suites: the caret's
-- motions on keys of their own, word motions by search, and a key that
-- folds. The plugin maps none of this itself. All of it goes through the
-- functions a configuration would call, which shows they can say it.
return function()
  local caret, ranges = require("crease.caret"), require("crease.ranges")
  local function map(mode, lhs, rhs)
    vim.keymap.set(mode, lhs, rhs, { silent = true })
  end
  -- on a closed fold these walk the drawn fold line
  local steps = { h = "h", l = "l", ["^"] = "^", ["_"] = "_", ["$"] = "$", ["<S-h>"] = "_", ["<S-l>"] = "$" }
  for lhs, key in pairs(steps) do
    map("n", lhs, function()
      caret.motion(key)
    end)
  end
  -- x, X and r change the character under the caret with the fold closed;
  -- v opens the fold to select from it
  for _, key in ipairs({ "x", "X", "r" }) do
    map("n", key, function()
      caret.edit(key)
    end)
  end
  map("n", "v", function()
    caret.visual()
  end)
  -- w, e and b go by search from one word of letters and digits to the
  -- next (w backwards): over a fold line they pass its dots by
  for lhs, motion in pairs({ w = { [[\w\+]], "b" }, e = { [[\w\+]], "" }, b = { [[\w\+\>]], "e" } }) do
    local function run()
      vim.fn.search(motion[1], motion[2])
    end
    map("x", lhs, run)
    map("n", lhs, function()
      caret.motion(lhs, run, true)
    end)
  end
  -- W, E and B are Vim's own WORD motions on other keys: these open a
  -- fold whose dots they cross, and go on inside it
  for lhs, key in pairs({ W = "B", E = "W", B = "E" }) do
    map("x", lhs, key)
    map("n", lhs, function()
      caret.motion(key, nil, false)
    end)
  end
  -- insert mode is left where the insert ended, not a column back: by a
  -- jump to the mark of that place
  map("i", "<Esc>", "<Esc>`^")
  -- a search visits a closed fold its match is in (N is another key's)
  for _, key in ipairs({ "n", "*", "#" }) do
    map("n", key, function()
      require("crease.search").motion(key)
    end)
  end
  -- the key that folds: a fold closed around the cursor gets the caret
  map("n", ",d", function()
    ranges.toggle()
    caret.refresh()
  end)
end
