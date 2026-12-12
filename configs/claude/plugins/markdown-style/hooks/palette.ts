// Colours and icons as the owner's Neovim draws markdown with render-markdown.nvim.
//
// Measured 2026-12-10 with headless Neovim on the owner's config (LazyVim, theme
// configs/nvim/colors/tokyo-dark-plus.lua, render-markdown.nvim defaults plus
// LazyVim's markdown extra), by resolving each highlight group render-markdown
// links to (`nvim_get_hl(0, { name, link = false })`):
//
//   heading text    @markup.heading.N.markdown   (theme: c.blue c.func c.cyan c.green c.orange2 c.constant)
//   heading bar     RenderMarkdownHNBg           (theme: tint(colour, 0.15) on c.bg)
//   code label      @label (name), mini.icons    (render-markdown code.language_icon/name)
//   bullet          RenderMarkdownBullet -> Normal
//   checkbox        @markup.list.unchecked/checked (drawing turned off by LazyVim; shown raw)
//   quote           @markup.quote, icon '▋'
//   callouts        DiagnosticInfo/Ok/Hint/Warn/Error
//   table           RenderMarkdownTableHead -> @markup.heading, TableRow -> Normal
//   inline code     @markup.raw (RenderMarkdownCodeInline has no background here)
//   bold            @markup.strong
//   links           @markup.link.label.markdown_inline
//   rule            RenderMarkdownDash -> LineNr
//   your prompt     ClaudeReaderPrompt (the view's tint for the owner's own prompts),
//                   ClaudeReaderYou (the view's colour for the owner as speaker)
//
// One deliberate difference: render-markdown's code background (RenderMarkdownCode
// -> ColorColumn) is empty in this theme, so Neovim draws code blocks without one.
// The brief asks for a background, so `codeBg` is the theme's c.bg_dark.

export const palette = {
  fg: '#c0caf5',
  headings: [
    { fg: '#7aa2f7', bg: '#313a57' },
    { fg: '#e5c07b', bg: '#413f45' },
    { fg: '#36c0c0', bg: '#273f4f' },
    { fg: '#9ece6a', bg: '#364142' },
    { fg: '#d19a66', bg: '#3e3941' },
    { fg: '#7dcfff', bg: '#314158' },
  ],
  codeBg: '#1d1f2d',
  codeLabel: '#c8c8c8',
  bullet: '#c0caf5',
  checkbox: '#6796e6',
  quote: '#9ece6a',
  inlineCode: '#7aa2f7',
  bold: '#bb9af7',
  link: '#3794ff',
  rule: '#484b5c',
  tableHead: '#bb9af7',
  tableRow: '#c0caf5',
  prompt: '#2d344e',
  you: '#7aa2f7',
  callout: {
    info: '#7aa2f7',
    success: '#b3f6c0',
    hint: '#1abc9c',
    warn: '#d79a42',
    error: '#f77676',
  },
} as const

// How a fenced block is laid out. Measured 2026-12-12 in Claude Code 2.1.346 by
// selecting with the mouse: a Box's background fill is never copied, but every
// column left of the text is, as spaces. The copy label copies the source as
// written in every layout.
//   flush   true: the block starts in column 1, out of the reply's indent and any
//           list's, so a selection holds the code as written. false: in place,
//           and every selected line after the first carries the indent.
//   width   'block': the tint as wide as the longest line plus one (render-markdown's
//           `width = 'block'`); 'full': across the whole width. Either copies clean.
export const codeLayout: { flush: boolean; width: 'block' | 'full' } = { flush: true, width: 'block' }
export const copyIcon = '\u{f018f}'

// render-markdown defaults (settings.lua): bullets per nesting level, the quote
// bar, the table border, the rule character. Written as escapes: they are Nerd
// Font glyphs, which many editors and viewers draw as blanks.
export const bullets = ['\u{25cf}', '\u{25cb}', '\u{25c6}', '\u{25c7}'] as const
export const quoteIcon = '\u{258b}'
export const ruleChar = '─'
export const tableBorder = {
  top: ['┌', '┬', '┐'],
  mid: ['├', '┼', '┤'],
  bottom: ['└', '┴', '┘'],
  vertical: '│',
  horizontal: '─',
} as const

type CalloutKind = keyof typeof palette.callout
// render-markdown's callouts (settings.lua M.callout.default): GitHub's five and
// Obsidian's, the raw marker lower-cased -> rendered title and colour.
export const callouts: Record<string, { title: string; kind: CalloutKind | 'quote' }> = {
  abstract: { title: '\u{f0a38} Abstract', kind: 'info' },
  attention: { title: '\u{f002a} Attention', kind: 'warn' },
  bug: { title: '\u{f0a30} Bug', kind: 'error' },
  caution: { title: '\u{f0ce6} Caution', kind: 'error' },
  check: { title: '\u{f012c} Check', kind: 'success' },
  cite: { title: '\u{f11a8} Cite', kind: 'quote' },
  danger: { title: '\u{f140c} Danger', kind: 'error' },
  done: { title: '\u{f012c} Done', kind: 'success' },
  error: { title: '\u{f140c} Error', kind: 'error' },
  example: { title: '\u{f0279} Example', kind: 'hint' },
  fail: { title: '\u{f0156} Fail', kind: 'error' },
  failure: { title: '\u{f0156} Failure', kind: 'error' },
  faq: { title: '\u{f0625} Faq', kind: 'warn' },
  help: { title: '\u{f0625} Help', kind: 'warn' },
  hint: { title: '\u{f0336} Hint', kind: 'success' },
  important: { title: '\u{f017e} Important', kind: 'hint' },
  info: { title: '\u{f02fd} Info', kind: 'info' },
  missing: { title: '\u{f0156} Missing', kind: 'error' },
  note: { title: '\u{f02fd} Note', kind: 'info' },
  question: { title: '\u{f0625} Question', kind: 'warn' },
  quote: { title: '\u{f11a8} Quote', kind: 'quote' },
  success: { title: '\u{f012c} Success', kind: 'success' },
  summary: { title: '\u{f0a38} Summary', kind: 'info' },
  tip: { title: '\u{f0336} Tip', kind: 'success' },
  tldr: { title: '\u{f0a38} Tldr', kind: 'info' },
  todo: { title: '\u{f05e1} Todo', kind: 'info' },
  warning: { title: '\u{f002a} Warning', kind: 'warn' },
}

export function calloutColor(kind: CalloutKind | 'quote'): string {
  return kind === 'quote' ? palette.quote : palette.callout[kind]
}

// render-markdown's link icons (settings.lua M.link.default.custom). Its `url`
// patterns are matched against the host; the longest matching pattern wins, so
// the plain web globe only takes what no site matched.
const linkIcons: [RegExp, string][] = [
  [/^https?:\/\/([^/]*\.)?ycombinator\.com/, '\u{f2e5} '],
  [/^https?:\/\/([^/]*\.)?stackoverflow\.com/, '\u{f04cc} '],
  [/^https?:\/\/([^/]*\.)?steampowered\.com/, '\u{f1b6} '],
  [/^https?:\/\/([^/]*\.)?wikipedia\.org/, '\u{f05ac} '],
  [/^https?:\/\/([^/]*\.)?microsoft\.com/, '\u{ed04} '],
  [/^https?:\/\/([^/]*\.)?youtube[^.]*\.com/, '\u{f05c3} '],
  [/^https?:\/\/([^/]*\.)?linkedin\.com/, '\u{f033b} '],
  [/^https?:\/\/([^/]*\.)?discord\.com/, '\u{f066f} '],
  [/^https?:\/\/([^/]*\.)?twitter\.com/, '\u{f099} '],
  [/^https?:\/\/([^/]*\.)?github\.com/, '\u{f02a4} '],
  [/^https?:\/\/([^/]*\.)?gitlab\.com/, '\u{f0ba0} '],
  [/^https?:\/\/([^/]*\.)?google\.com/, '\u{f02ad} '],
  [/^https?:\/\/([^/]*\.)?reddit\.com/, '\u{f044d} '],
  [/^https?:\/\/([^/]*\.)?neovim\.io/, '\u{e6ae} '],
  [/^https?:\/\/([^/]*\.)?apple\.com/, '\u{e635} '],
  [/^https?:\/\/([^/]*\.)?slack\.com/, '\u{f04b1} '],
  [/^https?:\/\/([^/]*\.)?youtu\.be/, '\u{f05c3} '],
  [/^https?:\/\/([^/]*\.)?x\.com/, '\u{e8c9} '],
]

export function linkIcon(href: string): string {
  for (const [pattern, icon] of linkIcons) if (pattern.test(href)) return icon
  if (/^mailto:/.test(href)) return '\u{f0013} '
  if (/^http/.test(href)) return '\u{f059f} '
  return '\u{f0339} '
}
export const wikiIcon = '\u{f15d6} '

// mini.icons' filetype glyphs (with the owner's `tools` override in
// configs/nvim/lua/plugins/claude-reader.lua) and their colours in this theme,
// keyed by filetype. MiniIconsGrey has no colour of its own here, so it draws in
// Normal.
const grey = '#c0caf5'
const C = {
  azure: '#e5c07b',
  blue: '#7aa2f7',
  green: '#b3f6c0',
  orange: '#d79a42',
  purple: '#7dcfff',
  red: '#f77676',
  yellow: '#d79a42',
}
const icons: Record<string, [string, string]> = {
  'ps1': ['\u{f0a0a}', C.blue],
  applescript: ['\u{f0035}', C.yellow],
  bash: ['\u{e691}', C.green],
  c: ['\u{f0671}', C.blue],
  clojure: ['\u{e768}', C.green],
  conf: ['\u{f0493}', grey],
  cpp: ['\u{f0672}', C.azure],
  cs: ['\u{f031b}', C.green],
  css: ['\u{f031c}', C.azure],
  csv: ['\u{e64a}', C.green],
  dart: ['\u{e798}', C.blue],
  diff: ['\u{f0993}', C.red],
  dockerfile: ['\u{f0868}', C.blue],
  dosini: ['\u{f0bc2}', C.azure],
  elixir: ['\u{e62d}', C.purple],
  erlang: ['\u{e7b1}', C.red],
  fish: ['\u{e691}', grey],
  gitconfig: ['\u{f0493}', C.orange],
  go: ['\u{f07d3}', C.azure],
  graphql: ['\u{f0877}', C.red],
  haskell: ['\u{f0c92}', C.purple],
  hcl: ['\u{f0af5}', C.azure],
  html: ['\u{f031d}', C.orange],
  http: ['\u{f0337}', C.orange],
  java: ['\u{f0b37}', C.orange],
  javascript: ['\u{f031e}', C.yellow],
  javascriptreact: ['\u{e625}', C.azure],
  json: ['\u{f0626}', C.yellow],
  just: ['\u{f05b7}', C.orange],
  kotlin: ['\u{f1219}', C.blue],
  lua: ['\u{f08b1}', C.azure],
  make: ['\u{f1064}', grey],
  markdown: ['\u{f0354}', grey],
  nginx: ['\u{f0c13}', C.green],
  nix: ['\u{f1105}', C.azure],
  ocaml: ['\u{e67a}', C.orange],
  perl: ['\u{e67e}', C.azure],
  php: ['\u{f031f}', C.purple],
  proto: ['\u{f1a0}', C.red],
  python: ['\u{f0320}', C.yellow],
  r: ['\u{f07d4}', C.blue],
  ruby: ['\u{f0d2d}', C.red],
  rust: ['\u{f1617}', C.orange],
  scala: ['\u{e737}', C.red],
  scss: ['\u{f07ec}', C.red],
  sh: ['\u{e691}', grey],
  sql: ['\u{f01bc}', grey],
  svelte: ['\u{e697}', C.orange],
  swift: ['\u{f06e5}', C.orange],
  terraform: ['\u{f1062}', C.blue],
  tex: ['\u{e69b}', C.green],
  text: ['\u{f09aa}', C.yellow],
  toml: ['\u{e6b2}', C.orange],
  tools: ['\u{f1064}', grey],
  typescript: ['\u{f06e6}', C.azure],
  typescriptreact: ['\u{e7ba}', C.blue],
  typst: ['\u{f0b1b}', C.azure],
  vim: ['\u{e7c5}', C.green],
  vue: ['\u{f0844}', C.green],
  xml: ['\u{f05c0}', C.orange],
  yaml: ['\u{e6a8}', C.purple],
  zig: ['\u{e6a9}', C.orange],
  zsh: ['\u{e691}', C.green],
}
const aliases: Record<string, string> = {
  py: 'python',
  ts: 'typescript',
  tsx: 'typescriptreact',
  js: 'javascript',
  jsx: 'javascriptreact',
  mjs: 'javascript',
  cjs: 'javascript',
  shell: 'sh',
  console: 'sh',
  jsonc: 'json',
  json5: 'json',
  md: 'markdown',
  rs: 'rust',
  golang: 'go',
  'c++': 'cpp',
  yml: 'yaml',
  txt: 'text',
  plaintext: 'text',
  makefile: 'make',
  rb: 'ruby',
  kt: 'kotlin',
  csharp: 'cs',
  'c#': 'cs',
  ini: 'dosini',
  powershell: 'ps1',
  pwsh: 'ps1',
  latex: 'tex',
  docker: 'dockerfile',
  tf: 'terraform',
}

export function languageIcon(language: string): { glyph: string; color: string } {
  const key = language.toLowerCase()
  const [glyph, color] = icons[aliases[key] ?? key] ?? ['\u{f0214}', grey]
  return { glyph, color }
}
