-- The toggle on gopls's folds: the branches of an if / else if / else one
-- at a time and beside each other, a literal, the imports. (The same on
-- the stand-in server, with every order and every pair of lines, is
-- tests/toggle.lua.)
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local crease = require("crease")
local ranges = require("crease.ranges")
local folds = require("crease.window.folds")

crease.setup()
lib.suite({ server = "gopls", dir = "go", file = "main.go" }, function(t)
  local check = t.check
  local buf = vim.api.nvim_get_current_buf()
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
  local normalised = "3..6 8..9 10..13 15..23 16..22 16..18 18..22 18..20 20..22 25..33 26..29 30..32"
  vim.wait(20000, function()
    return ranges.has(0) and spans(ranges.ranges(0)) == normalised
  end, 20)
  t.wait(100)
  check("the fixture's folds, from gopls", spans(ranges.ranges(0)), normalised)
  local is_range = {}
  for span in normalised:gmatch("%S+") do
    is_range[span] = true
  end
  -- (and a run of regions each ending on the line the next begins on:
  -- some branches of a chain, which close as one fold)
  local function runs(first, ended)
    for span in normalised:gmatch("%S+") do
      local s, e = span:match("^(%d+)%.%.(%d+)$")
      if tonumber(s) == ended and not is_range[first .. ".." .. e] then
        is_range[first .. ".." .. e] = true
        runs(first, tonumber(e))
      end
    end
  end
  for span in normalised:gmatch("%S+") do
    local s, e = span:match("^(%d+)%.%.(%d+)$")
    runs(tonumber(s), tonumber(e))
  end
  --- The lines where Vim's fold level is not the fold expression's (lines
  --- marked as a fold's end apart: the mark names the shallowest fold
  --- ending there, Vim counts the deepest).
  local function out_of_step()
    local bad = {}
    for line = 1, vim.api.nvim_buf_line_count(buf) do
      local level = crease.foldexpr(line)
      if not level:find("<", 1, true) and vim.fn.foldlevel(line) ~= tonumber((level:gsub(">", ""))) then
        bad[#bad + 1] = line
      end
    end
    return bad
  end
  --- Toggle on each of the lines in turn, from everything open.
  local function toggled(...)
    vim.cmd("normal! zR")
    for _, line in ipairs({ ... }) do
      vim.api.nvim_win_set_cursor(0, { line, 0 })
      ranges.toggle()
    end
    return closed()
  end

  -- one region
  check("inside the else: the else alone, from `} else {`", toggled(21), "20..22")
  check("the lines of the branches before it are in no closed fold", {
    vim.fn.foldclosed(17),
    vim.fn.foldclosed(19),
    vim.fn.foldclosed(20),
  }, { -1, -1, 20 })
  check("inside the if: the if alone, through `} else if ... {`", toggled(17), "16..18")
  check("on the if's first line: the branch, not the chain that starts there too", toggled(16), "16..18")
  check("inside the else if: from `} else if` through `} else {`", toggled(19), "18..20")
  check("on `} else {`: the else", toggled(20), "20..22")
  check("inside a literal: the literal through its closer", toggled(27), "26..29")
  check("on the function's first line: the function", toggled(25), "25..33")
  check("inside the imports: the imports", toggled(4), "3..6")
  check("a second toggle opens what the first closed", toggled(21, 21), "")
  check("Vim's folds agree with the fold expression", out_of_step(), {})

  -- two and three, in every order
  check("if, else if: the two are one fold, and the else is left open", toggled(17, 19), "16..20")
  check("else if, if: the same", toggled(19, 17), "16..20")
  check("if, else if, else: the whole chain", toggled(17, 19, 21), "16..22")
  check("if, else: side by side", toggled(17, 21), "16..18 20..22")
  check("else, if: side by side", toggled(21, 17), "16..18 20..22")
  check("else if, else: the chain of the last two", toggled(19, 21), "18..22")
  check("else, else if: the chain of the last two", toggled(21, 19), "18..22")
  check("if, else, else if: the whole chain", toggled(17, 21, 19), "16..22")
  check("else if, else, if: the whole chain", toggled(19, 21, 17), "16..22")
  toggled(21, 19)
  vim.cmd("19foldopen")
  check("the chain opened again: the branch folded first is closed inside it", closed(), "20..22")
  check("Vim's folds agree with the fold expression after all that", out_of_step(), {})

  -- every line, then every pair of lines: what closes is a whole region
  -- around the cursor, and Vim's folds stay in step
  --- The toggle, where a line in no region gets Vim's own error: read, not
  --- printed.
  local function toggle()
    pcall(vim.api.nvim_exec2, [[lua require("crease.ranges").toggle()]], { output = true })
  end
  local wrong, last = {}, vim.api.nvim_buf_line_count(buf)
  local covered = {} -- the lines that are in some region
  for _, r in ipairs(ranges.ranges(0)) do
    for line = r[1], r[2] do
      covered[line] = true
    end
  end
  for first = 1, last do
    for second = 0, last do
      vim.cmd("normal! zR")
      vim.api.nvim_win_set_cursor(0, { first, 0 })
      toggle()
      local once = folds.closed(0)
      local fault
      if
        #once > 1 or (#once == 1 and not (is_range[spans(once)] and once[1].start <= first and first <= once[1].stop))
      then
        fault = "closed " .. spans(once)
      elseif #once == 0 and covered[first] then
        fault = "closed nothing, on a line that is in a region"
      elseif second > 0 then
        local was = vim.fn.foldclosed(second) ~= -1
        vim.api.nvim_win_set_cursor(0, { second, 0 })
        toggle()
        local twice = folds.closed(0)
        for _, f in ipairs(twice) do
          if not is_range[spans({ f })] then
            fault = "then closed " .. spans(twice)
          end
        end
        if was and #twice ~= 0 then
          fault = "the closed fold did not open: " .. spans(twice)
        end
      end
      if not fault and #out_of_step() > 0 then
        fault = "out of step at " .. table.concat(out_of_step(), ",")
      end
      if fault then
        wrong[#wrong + 1] = first .. (second > 0 and (" then " .. second) or "") .. ": " .. fault
      end
    end
  end
  check("a toggle on every line, and then on every other", { #wrong, wrong[1] }, { 0, nil })
end)
