# crease.nvim

Folds for Neovim that read like the code they hide.

**Status: early.** `setup()` gives a file folds from its language server
(with the closing bracket inside the fold), from treesitter, or from its
indentation, draws a closed fold as a line of code
(`func main() { ... }`), and closes again what was closed when a file is
next opened. A caret on the fold line shows where the cursor is on a
closed fold; nothing is mapped yet, so no key moves it, and folds are opened
and closed with Vim's own keys.

## What it will do

- Take folds from the language server, and hide the closing bracket with
  the fold: `func main() { ... }`, not a dangling `}` on the next line.
- Let `} else {` belong to whichever branch you fold, so folding the else
  leaves the if alone.
- Remember closed folds across sessions by the text they hide, not by line
  number.
- Draw the fold line with the code's own highlighting, and put a caret on
  it that the usual motions move.

## Requirements

Neovim 0.11 or newer.

## Setup

```lua
require("crease").setup()
```

See `:help crease` for the options.

When something is not as expected, run `:checkhealth crease` from the window
in question: it says how that window folds, and why.

## Tests

```
make test          # needs nothing but Neovim
make test-bench    # needs language servers and treesitter parsers
```

`tests/bench.lua` says which servers (gopls, rust-analyzer, vtsls, zls,
clangd and ten more) and where the second kind looks for them. A suite
whose server or parser is missing is skipped.

## License

MIT
