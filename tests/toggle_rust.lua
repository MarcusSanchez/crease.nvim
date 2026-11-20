-- The toggle on rust-analyzer's folds: a wrapped signature and its body
-- fold apart and together, a match, a literal. And what the three-branch
-- if does today, which is not what is wanted.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")
local crease = require("crease")
local ranges = require("crease.ranges")
local folds = require("crease.folds")

crease.setup()
lib.suite({ server = "rust_analyzer", dir = "rust", file = "src/lib.rs", timeout = 120000 }, function(t)
  local check = t.check
  local function spans(list)
    local out = {}
    for _, r in ipairs(list or {}) do
      out[#out + 1] = (r[1] or r.start) .. ".." .. (r[2] or r.stop)
    end
    return table.concat(out, " ")
  end
  local function closed()
    return spans(folds.closed(0))
  end
  local normalised = "1..2 4..5 6..8 10..42 11..15 12..14 17..41 17..22 22..41 23..26 "
    .. "27..33 27..31 27..29 29..33 29..31 31..33 35..37"
  vim.wait(60000, function()
    return ranges.has(0) and spans(ranges.ranges(0)) == normalised
  end, 50)
  t.wait(200)
  check("the fixture's folds, from rust-analyzer", spans(ranges.ranges(0)), normalised)
  check("the imports are closed as the file opens", closed(), "1..2")
  --- Toggle on each of the lines in turn, from everything open.
  local function toggled(...)
    vim.cmd("normal! zR")
    for _, line in ipairs({ ... }) do
      vim.api.nvim_win_set_cursor(0, { line, 0 })
      ranges.toggle()
    end
    return closed()
  end

  -- parameters and body
  check("on a wrapped signature: the parameters, through `) -> ... {`", toggled(17), "17..22")
  check("inside the parameters: the same", toggled(19), "17..22")
  check("on `) -> ... {`: the body, from there", toggled(22), "22..41")
  check("inside the body: the body, from `) -> ... {`", toggled(38), "22..41")
  check("on the function's closer: the body", toggled(41), "22..41")
  check("the parameters, then the body: the whole function", toggled(19, 38), "17..41")
  check("the body, then the parameters: the whole function", toggled(38, 19), "17..41")
  toggled(19, 38)
  vim.cmd("17foldopen")
  check("the function opened again: the parameters are still closed", closed(), "17..22")
  check("the parameters opened, then the body folded: the line is the body's again", toggled(19, 19, 38), "22..41")

  -- the function is a chain of the two, and so has no line of its own
  vim.cmd("normal! zR")
  check("the whole function closes with parameters and body open", {
    folds.close_exact(17, 41),
    closed(),
  }, { true, "17..41" })
  vim.cmd("17foldopen")
  check("and opened again, neither of them is closed", closed(), "")

  -- other regions
  check("inside a match: the match", toggled(24), "23..26")
  check("inside a one-branch if: the if", toggled(36), "35..37")
  check("inside a struct literal: the literal", toggled(13), "12..14")
  check("the function around it folds over it", toggled(13, 11), "11..15")
  check("inside the struct: the struct", toggled(7), "6..8")
  check("on the doc comment: the comment", toggled(4), "4..5")
  check("a fold in the body and the parameters beside it are no neighbours", toggled(24, 19), "17..22 23..26")

  -- the three-branch if: each branch by itself
  check("inside the if: the if", toggled(28), "27..29")
  check("inside the else if: the else if", toggled(30), "29..31")
  check("inside the else: the else", toggled(32), "31..33")
  check("if and else, which share no line: side by side", toggled(28, 32), "27..29 31..33")
  check("if, else, else if: the whole chain", toggled(28, 32, 30), "27..33")
  -- KNOWN LIMIT, not the behaviour wanted. rust-analyzer names the else if
  -- with the else as a region of its own, the plugin adds the if with the
  -- else if, and the two cross: Vim holds neither as a fold. A toggle that
  -- would fold one of them folds nothing. (Go has no such region, and there
  -- these fold the whole chain or the last two: tests/toggle_go.lua.)
  check("known limit: beside a closed branch, three orders of two toggles fold nothing more", {
    toggled(28, 30),
    toggled(30, 28),
    toggled(30, 32),
  }, { "27..29", "29..31", "29..31" })
  check("known limit: else, else if: the whole chain, where Go folds the last two", toggled(32, 30), "27..33")
end)
