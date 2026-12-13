-- Fold shapes in Nix, with treesitter: nil gives no folds.
local here = debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$")
local lib = dofile(here .. "/helpers/lib.lua")

require("crease").setup()
vim.lsp.enable("nil_ls")
lib.suite({ server = "nil_ls", dir = "nix", file = "pkgs.nix", timeout = 90000 }, function(t)
  local check = t.check
  local s = dofile(here .. "/helpers/shapes.lua")(t)
  if not vim.treesitter.language.add("nix") then
    lib.skip("no treesitter parser for nix")
  end
  t.wait(1500)
  check("folds are treesitter's (no server ranges)", require("crease.ranges").has(0), false)
  check("the fold expression is the plugin's", vim.wo.foldexpr, "v:lua.require'crease'.foldexpr()")

  s.shape("an attribute set that is a value", 5, "4..6", "  inputs = { ... };")
  s.shape("an attribute set that is an argument", 11, "10..12", "      pkgs = import nixpkgs { ... };")
  s.shape("a list", 14, "13..16", "      names = [ ... ];")
  s.shape("a string of several lines", 18, "17..20", "      script = '' ... '';")
  s.shape("an if that wraps", 23, "22..24", "        if x > 1 ...")
  s.shape("the attribute set a let ends in", 27, "26..29", "    { ... };")
  s.shape("the whole file", 2, "1..30", "{ ... }")
  vim.cmd("normal! zR")

  --- A file of the lines beside the fixture, shown, folded by treesitter.
  local function file(name, lines)
    vim.fn.writefile(lines, name)
    vim.cmd.edit(name)
    assert(s.folded(), name .. ": no folds from treesitter")
    return vim.api.nvim_get_current_buf()
  end
  --- Back to the fixture, the file gone.
  local function done(buf, name)
    vim.cmd("normal! zR")
    vim.cmd("buffer pkgs.nix")
    -- (what a server's attaching put off is run before its buffer goes:
    -- an older Neovim warns of a client not attached to it otherwise)
    vim.wait(20)
    vim.api.nvim_buf_delete(buf, { force = true })
    vim.fn.delete(name)
  end

  -- shapes the checks above do not have: a set in a let, a list in an
  -- argument, a string of several lines in an argument, the set after in
  local buf = file("more.nix", {
    "{ lib, pkgs, ... }:", -- 1
    "let", -- 2
    "  cfg = {", -- 3
    "    enable = true;", -- 4
    "  };", -- 5
    "in", -- 6
    "{", -- 7
    "  options.x = lib.mkOption {", -- 8
    "    default = [", -- 9
    "      1", -- 10
    "      2", -- 11
    "    ];", -- 12
    "  };", -- 13
    "  config = lib.mkIf cfg.enable {", -- 14
    "    text = ''", -- 15
    "      line", -- 16
    "    '';", -- 17
    "  };", -- 18
    "}", -- 19
  })
  s.shape("a set in a let", 4, "3..5", "  cfg = { ... };")
  s.shape("a list", 10, "9..12", "    default = [ ... ];")
  s.shape("a set that is an argument, from its own line", 8, "8..13", "  options.x = lib.mkOption { ... };")
  s.shape("a string of several lines", 16, "15..17", "    text = '' ... '';")
  s.shape("the set after in, from its own line", 7, "7..19", "{ ... }")
  local unclosed, unsound, count = s.sweep()
  check("every fold of the file closes on its own lines and reads as what is in the buffer", {
    count > 2,
    unclosed,
    unsound,
  }, { true, {}, {} })
  done(buf, "more.nix")
end)
