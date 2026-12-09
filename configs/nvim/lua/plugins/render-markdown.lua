return {
  {
    -- Completions for checkboxes (after a list marker) and callouts (after "> "), in every filetype
    -- render-markdown draws. Its blink.cmp source rather than its in-process LSP: blink adds
    -- the source to each of those filetypes on top of the list in blink.lua, whereas the LSP
    -- route needs blink's "lsp" source in markdown, which would bring marksman's
    -- suggestions back.
    "MeanderingProgrammer/render-markdown.nvim",
    optional = true,
    opts = { completions = { blink = { enabled = true } } },
  },
}
