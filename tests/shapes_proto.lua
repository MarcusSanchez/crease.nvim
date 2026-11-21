-- Fold shapes in Protobuf, with buf: imports fold as the file opens;
-- messages, enums and services.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/lib.lua")

require("crease").setup()
vim.lsp.enable("buf_ls")
lib.suite({ server = "buf_ls", dir = "proto", file = "acme/v1/shapes.proto", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/shapes.lua")(t)
  if not vim.treesitter.language.add("proto") then
    lib.skip("no treesitter parser for proto")
  end
  check("folds come from buf_ls", s.ranges(60000), true)
  check("the fold expression is the plugin's", vim.wo.foldexpr, "v:lua.require'crease'.foldexpr()")

  check("imports fold on open", s.span(5) .. " " .. s.text(5), "5..6 import ...")
  s.shape("a run of comment lines", 9, "8..9", "// A comment ...")
  s.shape("a message", 11, "10..18", "message Account { ... }")
  s.shape("a message inside a message", 14, "13..15", "  message Address { ... }")
  s.shape("an enum", 21, "20..23", "enum Role { ... }")
  s.shape("a service, from its own line", 25, "25..30", "service AccountService { ... }")
  s.shape("an rpc with a body", 27, "26..28", "  rpc GetAccount(GetAccountRequest) returns (Account) { ... }")
end)
