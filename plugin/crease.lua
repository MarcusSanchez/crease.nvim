-- The plugin starts by itself, the first time it has something to do:
-- require("crease").wait() says when. `vim.g.loaded_crease` set before
-- this is read keeps it from that: it then starts where setup() is called
-- (a setup() called while Neovim is starting has it wait as this does).
if vim.g.loaded_crease then
  return
end
vim.g.loaded_crease = true
require("crease").wait()
