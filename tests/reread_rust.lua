-- A file changed on disk and read again, with a real server: what was
-- closed is closed again among rust-analyzer's folds of the new text.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local crease = require("crease")
local ranges = require("crease.ranges")
local folds = require("crease.window.folds")

crease.setup()
lib.suite({ server = "rust_analyzer", dir = "rust", file = "src/lib.rs", timeout = 120000 }, function(t)
  local check = t.check
  local function closed()
    local out = {}
    for _, fold in ipairs(folds.closed(0)) do
      out[#out + 1] = fold.start .. ".." .. fold.stop
    end
    return table.concat(out, " ")
  end
  local function line(lnum)
    return (vim.fn.foldtextresult(lnum):gsub("%s+$", ""))
  end
  assert(
    vim.wait(120000, function()
      return ranges.has(0) and closed() == "1..2"
    end, 50),
    "rust-analyzer's folds did not come, or the imports did not close"
  )
  -- the wrapped signature of `add`, and the `else if` branch of its chain
  vim.cmd("normal! 18G")
  ranges.toggle()
  vim.cmd("normal! 30G")
  ranges.toggle()
  check("the imports, a wrapped signature and a branch of a chain, closed", {
    closed(),
    line(17),
    line(29),
  }, {
    "1..2 17..22 29..31",
    "    pub fn add( ... ) -> Result<usize, fmt::Error> {",
    "        } else if first.is_numeric() { ... } else {",
  })

  -- three lines more on top, one of them an import
  local text = vim.api.nvim_buf_get_lines(0, 0, -1, false)
  local changed = vim.list_extend({ "// changed on disk", "", "use std::io;" }, text)
  vim.fn.writefile(changed, vim.api.nvim_buf_get_name(0))
  vim.cmd("silent checktime")
  check("the file is read again, and its folds are not the server's for a moment", {
    vim.api.nvim_buf_line_count(0),
    ranges.has(0),
  }, { #text + 3, false })
  vim.wait(60000, function()
    return ranges.has(0) and closed() == "3..5 20..25 32..34"
  end, 50)
  check("what was closed is closed again where it is now, and reads the same", {
    closed(),
    line(20),
    line(32),
  }, {
    "3..5 20..25 32..34",
    "    pub fn add( ... ) -> Result<usize, fmt::Error> {",
    "        } else if first.is_numeric() { ... } else {",
  })
end)
