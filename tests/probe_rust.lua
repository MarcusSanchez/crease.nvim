-- rust-analyzer in the bench: it attaches to the fixture project and answers the
-- request folds are built from.
local lib = dofile(debug.getinfo(1, "S").source:sub(2):match("^(.*)/[^/]*$") .. "/lib.lua")
lib.suite({ server = "rust_analyzer", dir = "rust", file = "src/lib.rs" }, function(t)
  t.check("the plugin is loaded", vim.g.loaded_crease, true)
  local file = vim.api.nvim_buf_get_name(0)
  t.check("the file is the run's own copy of the fixture", vim.startswith(file, vim.env.CREASE_ROOT), false)
  t.check("the project is the server's root", t.client.root_dir, vim.fn.getcwd())
  t.check("the server says it folds", t.client.server_capabilities.foldingRangeProvider ~= nil, true)
  local ranges = t.request("textDocument/foldingRange", { textDocument = vim.lsp.util.make_text_document_params(0) })
  t.check("it answers with ranges", type(ranges) == "table" and #ranges > 0, true)
  local imports = vim.tbl_filter(function(r)
    return r.kind == "imports"
  end, type(ranges) == "table" and ranges or {})
  t.check("the imports are one range, marked as imports", #imports, 1)
end)
