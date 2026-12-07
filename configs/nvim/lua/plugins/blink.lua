return {
  "saghen/blink.cmp",
  opts = {
    sources = {
      per_filetype = {
        -- No "buffer" source in markdown
        markdown = { "path" },
        -- The draft of the Claude session (lua/claude_reader): prose, like markdown
        claudedraft = { "path" },
      },
    },
  },
}
