# crease.nvim

Folds for Neovim that read like the code they hide.

**Status: early.** The repository is being set up; nothing here folds yet.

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

## Tests

```
make test
```

## License

MIT
