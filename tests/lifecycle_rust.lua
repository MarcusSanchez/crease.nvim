-- rust-analyzer while it loads its workspace again: of a file opened just
-- then it says null, no folds and no error, and has them a moment later.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")
local ranges = require("crease.ranges")

require("crease").setup()
lib.suite({ server = "rust_analyzer", dir = "rust", file = "src/lib.rs", timeout = 120000 }, function(t)
  local check = t.check
  vim.wait(60000, function()
    return ranges.has(0)
  end, 50)
  check("the crate's own file is folded by rust-analyzer", ranges.has(0), true)

  local lines = {}
  for n = 1, 30 do
    vim.list_extend(lines, { "fn f" .. n .. "() {", "    let _ = 1;", "}" })
  end
  local folded = {}
  for round = 1, 3 do
    -- the manifest changes: the server loads the workspace again
    local manifest = vim.fn.readfile("Cargo.toml")
    manifest[#manifest + 1] = "# " .. round
    vim.fn.writefile(manifest, "Cargo.toml")
    t.client:notify("workspace/didChangeWatchedFiles", {
      changes = { { uri = vim.uri_from_fname(vim.fn.fnamemodify("Cargo.toml", ":p")), type = 2 } },
    })
    t.wait(150)
    -- and a file is opened while it does
    local name = ("src/opened%d.rs"):format(round)
    vim.fn.writefile(lines, name)
    vim.cmd.edit(name)
    local buf = vim.api.nvim_get_current_buf()
    vim.wait(20000, function()
      return ranges.has(buf)
    end, 20)
    folded[round] = ranges.has(buf) and #ranges.ranges(buf) or 0
  end
  check("a file opened while the server loads its workspace again gets its folds, each time", folded, { 30, 30, 30 })
end)
