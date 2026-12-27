# crease.nvim

Folds that read like the code they hide.

![A Go file folded and unfolded with the cursor moving along the fold lines](https://github.com/MarcusSanchez/crease.nvim/raw/assets/demo.gif)

A closed fold is drawn as the line of code it would be, in the colours it
has when open, with what closes it inside the fold:

```
func check(c Config) error { ... }
if err != nil { return err }
if a then ... elseif b then ... else ... end
import ...
```

## Features

- **Folds from the language server**, with treesitter and indentation behind
  it. Each fold takes the line that closes it, so no bracket is left
  dangling under a closed fold.
- **A fold line that reads as code**: the first line in its own
  highlighting, three dots for what is hidden, and what closes it.
- **Diagnostics show on a closed fold**: underlined on the text of the fold
  line, under the dots for one in the lines they hide, and with their sign
  in the sign column.
- **`} else {` goes with the branch you fold.** `zc` on an else closes the
  else and leaves the if alone.
- **A cursor on the fold line.** `h`, `l`, `w`, `b`, `$` and the rest walk a
  closed fold as it is drawn, `x` and `r` edit on it, and stepping into the
  dots opens the fold.
- **Searches reveal matches.** Highlighting opens folds that hide matches.
  Without highlighting, `n` opens the fold you land in until you leave it.
- **Closed folds are remembered** from one session to the next, by the text
  they hide and not by line number.
- **Import blocks close** when a file opens.
- **[flash.nvim](https://github.com/folke/flash.nvim)** labels what a closed
  fold shows, and jumps to it with the fold closed.

The keys are Vim's own: `za`, `zc`, `zA`, `zC`, and the motions you already
use. Off a closed fold each motion is the key itself.

## Requirements

- Neovim 0.11 or newer
- For region folding, use a language server that supplies folding ranges,
  such as gopls, rust-analyzer, lua_ls or clangd. By default, Python uses
  regions from its treesitter parser when available, even with a server.
- Without regions, Crease falls back to a treesitter folds query, then
  indentation. In these modes the fold keys use Vim's usual behaviour
  and Crease leaves import blocks alone.
- Optional: [flash.nvim](https://github.com/folke/flash.nvim)

## Installation

With [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{ "MarcusSanchez/crease.nvim" }
```

With Neovim's own `vim.pack` (0.12 or newer):

```lua
vim.pack.add({ "https://github.com/MarcusSanchez/crease.nvim" })
```

With a manager that installs from
[luarocks](https://luarocks.org/modules/marcussanchez/crease.nvim), it is
`crease.nvim` there (rocks.nvim: `:Rocks install crease.nvim`).

With any other plugin manager: install it. That is all: Crease starts by
itself the first time a file is read, and until then it sets nothing up.

To change an option, set `vim.g.crease = { ... }` in your init: Crease
starts by itself all the same, with your options.

Or call `require("crease").setup({ ... })` (with lazy.nvim,
`opts = { ... }`). That starts Crease where it is called, as it always has:
all of it is loaded there and then. Where both give options, `setup()`'s
hold. It can be called at any time, and again: files that are open are
taken up as they are.

If you have lazy.nvim load Crease on a key or an event of your own, give it
`opts = {}` too, so that it starts as it is loaded.

To have Crease start only where you call `setup()`, set
`vim.g.loaded_crease = true` before the plugin is loaded.

## Configuration

Every option is optional. The defaults:

```lua
require("crease").setup({
  -- where folds come from, in order of preference
  sources = { lsp = true, treesitter = true, indent = true },
  -- the Vim options set in the windows it takes over, or false for none
  options = { foldexpr = true, foldlevel = true, foldtext = true },
  -- close import blocks when a file opens
  close_imports = true,
  -- whether `zm` and `zM` close comments too; off, a key pressed on a
  -- comment closes it
  level_comments = false,
  -- draw a closed fold as a line of code; in Go, a folded error check as
  -- the one line it is
  line = { enabled = true, go_error_check = true },
  -- languages beside those built in, by filetype
  languages = {},
  -- remember what is closed in a file for the next time it is opened
  persist = {
    enabled = true,
    dir = vim.fn.stdpath("state") .. "/crease",
    -- which windows are not your view of a file
    skip_window = function(win)
      return vim.api.nvim_win_get_config(win).relative ~= ""
    end,
  },
  -- the cursor on a fold line; Vim's own hidden while it shows; whether a
  -- word motion crosses over a fold's dots where it would open the fold;
  -- whether a window made at the cursor (a hover) is moved to it
  caret = { enabled = true, hide_cursor = true, cross = false, floats = true },
  -- Reveal highlighted matches up to the matching-line limit.
  -- Above it, visit only the match the cursor lands on.
  search = { visit = true, unfold = true, limit = 1000 },
  -- the keys mapped, in Normal mode; false for none, or for any one
  keys = {
    toggle = "za",
    close = "zc",
    toggle_all = "zA",
    close_all = "zC",
    caret = {
      h = true, l = true, ["<Left>"] = true, ["<Right>"] = true,
      ["<BS>"] = true, ["<Space>"] = true, ["0"] = true, ["^"] = true,
      _ = true, ["<Bar>"] = true, ["$"] = true, ["<Home>"] = true,
      ["<End>"] = true, w = true, b = true, e = true, ge = true,
      W = true, B = true, E = true, gE = true, x = true, X = true,
      r = true, v = true,
    },
  },
  -- flash.nvim: "auto" (once it is loaded), true (load it) or false
  integrations = { flash = "auto" },
})
```

`:help crease` says what each one does.

## Usage

Nothing new to learn:

- `za` `zc` `zA` `zC` close and open by region, each with its count. Where
  two regions share a line (`} else {`), the line goes with the one you
  close.
- `h` `l` `<Left>` `<Right>` `<BS>` `<Space>` `0` `^` `_` `<Bar>` `$`
  `<Home>` `<End>` `w` `b` `e` `ge` `W` `B` `E` `gE` walk a closed fold as
  it is drawn. Stepping onto the dots opens the fold, and so does `$` on a
  fold line that ends in what the fold hides (its `}`, its `end`).
- `x` `X` `r` change the character the cursor shows on, with the fold
  closed. `.` repeats.
- `v` opens the fold to select, and closes it again afterwards. So does
  Insert mode. The line you are on stays where it is on the screen.
- `n` `N` `*` `#` `/` `?` keep their existing mappings. With `hlsearch`
  enabled, Crease opens folds that hide matches. Enable `incsearch` too
  to see them as you type. Run `:nohlsearch` to close folds opened for
  the search. The fold under the cursor stays open until you leave it.
  Folds you edited or opened by hand stay open.

Without highlighting, Crease opens the folds needed to visit the current
match. The same applies when a search exceeds `search.limit` (1,000 matching
lines by default). Set it to `0` to remove the line limit. See
`:help crease-search`.

By default, Crease leaves existing global mappings and leader keys
alone. Buffer-local mappings take precedence in their buffers. To override
an existing global mapping, name the key explicitly in `keys`.

## Recipes

### Your own keys

Each key can be given another, several, or none:

```lua
require("crease").setup({
  keys = {
    toggle = ",d",
    caret = {
      w = false,            -- not mapped
      ["<M-h>"] = "_",      -- a key that stands for another
      e = { cross = true }, -- a word motion that crosses over folds
    },
  },
})
```

Or map a key by hand to a fold command's own name, in your init. Its
default key is then left to Vim:

```lua
vim.keymap.set("n", ",d", "<Plug>(crease-toggle)")
```

The names are `<Plug>(crease-toggle)`, `<Plug>(crease-close)`,
`<Plug>(crease-toggle-all)` and `<Plug>(crease-close-all)`.

### LazyVim

LazyVim sets a fold expression of its own for files that have a treesitter
parser or a language server. Switch both off, and folding is the plugin's:

```lua
{ "nvim-treesitter/nvim-treesitter", opts = { folds = { enable = false } } },
{ "neovim/nvim-lspconfig", opts = { folds = { enabled = false } } },
```

LazyVim maps `n` and `N` itself. Nothing is to be done about that: a search
is followed whoever mapped its key.

### Keeping a window or a buffer out

```lua
vim.b.crease_disable = true -- this buffer, in any window
vim.w.crease_disable = true -- this window, whatever it shows
```

Crease checks these flags when a file is shown in the window. If the file
is already open, save any changes and run `:edit` to apply the flag.

A window that folds a way chosen for it (diff mode, a modeline, a
`:setlocal`) is left alone without being told.

### Sessions

A session saved with `folds` in 'sessionoptions' (Neovim's default) records
closed folds by line number. The plugin puts its own back after one is
loaded; this spares the detour:

```vim
set sessionoptions-=folds
```

### The hidden cursor

While the cursor shows on a fold line, Vim's own is hidden by colouring it
like the line it stands on. Most terminals can do that; Terminal.app cannot,
nor tmux unless it is told to pass cursor colours through. There a thin bar
shows at the start of the fold line. `caret = { hide_cursor = false }` shows
both cursors everywhere.

## When something is not as expected

Run `:checkhealth crease` from the window in question. It says how that
window folds and why, where its folds come from, which keys were left to
what held them, and whether flash is hooked into.

`:help crease-limits` lists what the plugin does not do.

## Contributing

Bug reports and questions are welcome as issues. Pull requests are not
being taken yet.

To read the source, begin at the top of `lua/crease/init.lua`: it says how
the parts stand to each other.

## License

MIT
