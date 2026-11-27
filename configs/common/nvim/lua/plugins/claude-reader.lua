-- Claude Code inside Neovim: the conversation as a read-only markdown buffer, the
-- native `claude` in a small terminal window under it, and a buffer to write long
-- prompts in. The code is in lua/claude_reader/ (start with init.lua, which lists the
-- keys), its Claude Code half in mods/nvim-reader/.
return {
  {
    -- Not a plugin to install: `virtual` only gives lazy.nvim the keys to load it on.
    "claude-reader",
    virtual = true,
    main = "claude_reader",
    config = true,
    cmd = "Claude",
    keys = {
      -- which-key group label, as LazyVim's ai extras define it.
      { "<leader>a", "", desc = "+ai" },
      {
        "<leader>aa",
        function()
          require("claude_reader").open()
        end,
        desc = "Claude",
      },
      {
        "<leader>as",
        function()
          require("claude_reader").open("split")
        end,
        desc = "Claude in a split",
      },
      {
        "<leader>av",
        function()
          require("claude_reader").open("vsplit")
        end,
        desc = "Claude in a vertical split",
      },
    },
  },
  {
    -- Draw the reader (filetype claudereader) like markdown. render-markdown takes its
    -- filetypes from this list, which lazy.nvim merges with LazyVim's.
    "MeanderingProgrammer/render-markdown.nvim",
    optional = true,
    ft = { "claudereader" },
  },
  {
    -- The reader puts tool calls in ```tools blocks; render-markdown labels a code block
    -- with its language's icon, and "tools" otherwise gets the generic file icon.
    "nvim-mini/mini.icons",
    optional = true,
    opts = { filetype = { tools = { glyph = "󱁤", hl = "MiniIconsGrey" } } },
  },
}
