-- Claude's view (lua/claude_draft/view.lua, drawn by lua/claude_reader/): the
-- conversation as a read-only markdown buffer, filetype claudereader. What it needs
-- from the plugins is here.
return {
  {
    -- Draw the view (filetype claudereader) like markdown. render-markdown takes its
    -- filetypes from this list, which lazy.nvim merges with LazyVim's.
    "MeanderingProgrammer/render-markdown.nvim",
    optional = true,
    ft = { "claudereader" },
    -- A code block's fence lines drawn as thin edges, not hidden: in your own prompts,
    -- whose lines the view tints, nothing else would show where a block ends, and
    -- the line after it would read as code.
    opts = { overrides = { filetype = { claudereader = { code = { border = "thin" } } } } },
  },
  {
    -- The view puts tool calls in ```tools blocks; render-markdown labels a code block
    -- with its language's icon, and "tools" otherwise gets the generic file icon.
    "nvim-mini/mini.icons",
    optional = true,
    opts = { filetype = { tools = { glyph = "󱁤", hl = "MiniIconsGrey" } } },
  },
}
