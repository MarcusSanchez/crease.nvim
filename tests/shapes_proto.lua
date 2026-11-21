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
  vim.cmd("normal! zR")

  --- A file of the lines beside the fixture, shown, folded by buf.
  local function file(name, lines)
    vim.fn.writefile(lines, name)
    vim.cmd.edit(name)
    assert(s.ranges(30000), name .. ": no folds from buf")
    return vim.api.nvim_get_current_buf()
  end
  --- Back to the fixture, the file gone.
  local function done(buf, name)
    vim.cmd("normal! zR")
    vim.cmd("buffer acme/v1/shapes.proto")
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.fn.delete(name)
  end

  -- shapes the checks above do not have: a oneof, an enum in a message,
  -- field options that wrap (a block comment is in the file and is no fold
  -- of this server's)
  local buf = file("acme/v1/more.proto", {
    'syntax = "proto3";', -- 1
    "", -- 2
    "package acme.v1;", -- 3
    "", -- 4
    "/*", -- 5
    " * A block comment.", -- 6
    " */", -- 7
    "message Event {", -- 8
    "  oneof payload {", -- 9
    "    string text = 1;", -- 10
    "    bytes data = 2;", -- 11
    "  }", -- 12
    "  map<string, string> labels = 3;", -- 13
    "  reserved 4, 5;", -- 14
    "  enum Kind {", -- 15
    "    KIND_UNSPECIFIED = 0;", -- 16
    "  }", -- 17
    "  Kind kind = 6 [", -- 18
    "    deprecated = true", -- 19
    "  ];", -- 20
    "}", -- 21
    "", -- 22
    "service Events {", -- 23
    "  rpc Watch(stream Event) returns (stream Event) {}", -- 24
    "}", -- 25
  })
  s.shape("a oneof", 10, "9..12", "  oneof payload { ... }")
  s.shape("an enum in a message", 16, "15..17", "  enum Kind { ... }")
  s.shape("field options that wrap", 19, "18..20", "  Kind kind = 6 [ ... ];")
  s.shape("a message, from a line of it that is in nothing smaller", 13, "8..21", "message Event { ... }")
  s.shape("a service", 24, "23..25", "service Events { ... }")
  local unclosed, unsound, count = s.sweep()
  check("every fold of the file closes on its own lines and reads as what is in the buffer", {
    count > 2,
    unclosed,
    unsound,
  }, { true, {}, {} })
  done(buf, "acme/v1/more.proto")
end)
