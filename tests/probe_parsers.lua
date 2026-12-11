-- Treesitter in the bench: for each language, the filetype finds its
-- parser, the buffer is highlighted and the folds query runs. A language
-- whose parser is not installed is skipped (CREASE_TEST_RUNTIME, see
-- tests/bench.lua); Lua and Markdown come with Neovim.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/helpers/lib.lua")
local languages = {
  -- filetype, parser, a few lines, where a keyword starts (0-based), and
  -- what its highlight is called
  { "lua", "lua", { "local function f()", "  return 1", "end" }, { 0, 0 }, "keyword" },
  { "markdown", "markdown", { "# Title", "", "text", "", "## Part", "", "more" }, { 0, 0 }, "markup.heading" },
  { "go", "go", { "package main", "", "func f() {", "\treturn", "}" }, { 2, 0 }, "keyword" },
  { "rust", "rust", { "fn f() {", "    let x = 1;", "}" }, { 0, 0 }, "keyword" },
  -- the parser is not named after the filetype: nvim-treesitter's plugin
  -- files say which it is
  { "typescriptreact", "tsx", { "const A = () => (", "  <div>", "    hi", "  </div>", ");" }, { 0, 0 }, "keyword" },
  { "sh", "bash", { "f() {", "  if true; then", "    echo hi", "  fi", "}" }, { 1, 2 }, "keyword" },
}
lib.suite({}, function(t)
  for _, case in ipairs(languages) do
    local filetype, lang, lines, at, group = unpack(case)
    if not vim.treesitter.language.add(lang) and filetype ~= "lua" and filetype ~= "markdown" then
      t.skip("no " .. lang .. " parser")
    else
      local buf = vim.api.nvim_create_buf(true, false)
      vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
      vim.api.nvim_set_current_buf(buf)
      vim.bo[buf].filetype = filetype
      t.check(filetype .. " is parsed as " .. lang, vim.treesitter.language.get_lang(filetype), lang)
      t.check(filetype .. " is highlighted", vim.treesitter.highlighter.active[buf] ~= nil, true)
      local ok, parser = pcall(vim.treesitter.get_parser, buf, lang)
      local tree = ok and parser and parser:parse()[1]
      local captures = {}
      if tree then
        for _, c in ipairs(vim.treesitter.get_captures_at_pos(buf, at[1], at[2])) do
          captures[#captures + 1] = c.capture
        end
      end
      t.check(
        ("%s: `%s` is a %s"):format(filetype, lines[at[1] + 1]:sub(at[2] + 1):match("^%S+"), group),
        vim.iter(captures):any(function(name)
          return vim.startswith(name, group)
        end),
        true
      )
      -- the folds query is found and can run (its predicates are known)
      local found, query = pcall(vim.treesitter.query.get, lang, "folds")
      local folds = -1
      if tree and found and query then
        folds = 0
        local ran = pcall(function()
          for _ in query:iter_matches(tree:root(), buf, 0, -1) do
            folds = folds + 1
          end
        end)
        folds = ran and folds or -1
      end
      t.check(filetype .. " has a folds query that finds folds", folds > 0, true)
    end
  end
end)
