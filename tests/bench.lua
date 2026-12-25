-- The Neovim the server-backed suites run in: this plugin, the language
-- servers the suites are about and the machine's treesitter parsers. No
-- plugin manager, nothing from the user's config.
--
--   nvim --clean -u tests/bench.lua
--
-- The servers are found on PATH: gopls, rust-analyzer, vtsls, zls, clangd,
-- lua-language-server, bash-language-server, ruff,
-- vscode-json-language-server, yaml-language-server, taplo, marksman, nil,
-- nixd, buf. A suite whose server is not there is skipped.
--
-- Stock Neovim bundles few parsers (c, lua, markdown, vim, vimdoc, query).
-- CREASE_TEST_RUNTIME names more: a list of directories, separated by ":",
-- that join the runtimepath ahead of Neovim's own, where an nvim-treesitter
-- install sits for its users. Two are worth naming:
--  - the directory parsers were installed into (`parser/<lang>.so` with
--    `queries/<lang>/`), which then replaces a bundled parser and its
--    queries together;
--  - nvim-treesitter itself: its plugin files tell Neovim which parser a
--    filetype uses (typescriptreact is tsx, sh is bash).
-- Without the variable the bench has the bundled parsers only.
--
-- Other plugins the suites are about come in the same way, from wherever
-- they are kept: a copy of flash.nvim for the flash suite, and one of
-- lazy.nvim for its check of flash loaded late. Neither is in this
-- repository, and a suite whose plugin is not there is skipped.
local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")

--- A path as a 'runtimepath' entry: the option is a comma-separated list.
local function entry(path)
  return (path:gsub(",", "\\,"))
end

-- The option is put together as a string. vim.opt's prepend() and append()
-- split on every comma, escaped or not, and drop what they take for a
-- repeated entry: two directories under one path with a comma in it would
-- lose the second.
local rtp = { entry(root) }
for dir in (vim.env.CREASE_TEST_RUNTIME or ""):gmatch("[^:]+") do
  rtp[#rtp + 1] = entry(dir)
end
rtp[#rtp + 1] = vim.o.runtimepath
vim.o.runtimepath = table.concat(rtp, ",")

vim.o.swapfile = false

-- The plugin does not start by itself here: a suite starts it when it
-- means to, by setup(), and what it opens before that is read with no
-- plugin. (tests/start.lua has it start by itself, in Neovims of its own.)
vim.g.loaded_crease = true

-- highlighting for every filetype a parser is found for
vim.api.nvim_create_autocmd("FileType", {
  callback = function(ev)
    pcall(vim.treesitter.start, ev.buf)
  end,
})

vim.lsp.config("gopls", {
  cmd = { "gopls" },
  filetypes = { "go" },
  root_markers = { "go.mod" },
})
vim.lsp.config("rust_analyzer", {
  cmd = { "rust-analyzer" },
  filetypes = { "rust" },
  root_markers = { "Cargo.toml" },
})
vim.lsp.enable({ "gopls", "rust_analyzer" })

-- Known here, and switched on by the suites that are about them
-- (`vim.lsp.enable`): a server enabled for every suite would attach to
-- every file of its filetypes, and some suites stage a server of their
-- own for a file of those.
vim.lsp.config("vtsls", {
  cmd = { "vtsls", "--stdio" },
  filetypes = { "typescript", "typescriptreact", "javascript", "javascriptreact" },
  root_markers = { "tsconfig.json", "package.json" },
})
vim.lsp.config("zls", {
  cmd = { "zls" },
  filetypes = { "zig" },
  root_markers = { "build.zig" },
})
vim.lsp.config("clangd", {
  cmd = { "clangd" },
  filetypes = { "c", "cpp" },
  root_markers = { "compile_flags.txt", "compile_commands.json" },
})
vim.lsp.config("lua_ls", {
  cmd = { "lua-language-server" },
  filetypes = { "lua" },
  root_markers = { ".luarc.json" },
})
-- (these two fold nothing: their files are folded by treesitter, with a
-- server attached that has no ranges to give)
vim.lsp.config("bashls", {
  cmd = { "bash-language-server", "start" },
  filetypes = { "sh", "bash" },
})
vim.lsp.config("ruff", {
  cmd = { "ruff", "server" },
  filetypes = { "python" },
})
vim.lsp.config("jsonls", {
  cmd = { "vscode-json-language-server", "--stdio" },
  filetypes = { "json", "jsonc" },
})
vim.lsp.config("yamlls", {
  cmd = { "yaml-language-server", "--stdio" },
  filetypes = { "yaml" },
})
vim.lsp.config("buf_ls", {
  cmd = { "buf", "lsp", "serve" },
  filetypes = { "proto" },
  root_markers = { "buf.yaml" },
})
-- (these three fold nothing either: treesitter folds their files)
vim.lsp.config("taplo", {
  cmd = { "taplo", "lsp", "stdio" },
  filetypes = { "toml" },
})
vim.lsp.config("marksman", {
  cmd = { "marksman", "server" },
  filetypes = { "markdown" },
})
vim.lsp.config("nil_ls", {
  cmd = { "nil" },
  filetypes = { "nix" },
})
-- (a second server for Nix, and one that folds: a suite is about one of
-- the two)
vim.lsp.config("nixd", {
  cmd = { "nixd" },
  filetypes = { "nix" },
})
