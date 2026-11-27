-- Claude Code inside Neovim: the conversation as a read-only markdown buffer, the
-- native `claude` in a small terminal window under it, a buffer to write long
-- prompts in, and a line in the statusline. The code is in lua/claude_reader/ (start
-- with init.lua, which lists the keys), its Claude Code half in mods/nvim-reader/.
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
    -- What Claude is doing, left of lualine's right half while a session runs:
    -- "✻ plan · working: Bash" (lua/claude_reader/status.lua).
    "nvim-lualine/lualine.nvim",
    optional = true,
    opts = function(_, opts)
      table.insert(opts.sections.lualine_x, 1, {
        function()
          return require("claude_reader.status").text()
        end,
        -- (Not before the session's code is loaded: that is <leader>aa's doing.)
        cond = function()
          return package.loaded["claude_reader.session"] ~= nil and require("claude_reader.session").current ~= nil
        end,
        color = function()
          return require("claude_reader.status").color()
        end,
      })
    end,
  },
  {
    -- Draw the reader (filetype claudereader) like markdown. render-markdown takes its
    -- filetypes from this list, which lazy.nvim merges with LazyVim's.
    "MeanderingProgrammer/render-markdown.nvim",
    optional = true,
    ft = { "claudereader" },
    -- A code block's fence lines drawn as thin edges, not hidden: in your own prompts,
    -- whose lines the reader tints, nothing else would show where a block ends, and
    -- the line after it would read as code.
    opts = { overrides = { filetype = { claudereader = { code = { border = "thin" } } } } },
  },
  {
    -- The reader puts tool calls in ```tools blocks; render-markdown labels a code block
    -- with its language's icon, and "tools" otherwise gets the generic file icon.
    "nvim-mini/mini.icons",
    optional = true,
    opts = { filetype = { tools = { glyph = "󱁤", hl = "MiniIconsGrey" } } },
  },
}
