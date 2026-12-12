import type { ElementTable, RenderElement, RenderSurface } from 'claude-code'

import { cellWidth, parseInline } from './markdown'
import type { Align, Block, ListItem, Span } from './markdown'
import {
  bullets,
  calloutColor,
  callouts,
  codeLayout,
  copyIcon,
  languageIcon,
  linkIcon,
  palette,
  quoteIcon,
  ruleChar,
  tableBorder,
  wikiIcon,
} from './palette'

type T = ElementTable<'terminal'>

// What the drawing knows besides the blocks: the element table and the columns it
// has (the transcript's width less the reply's two-column gutter, less any list
// markers). `columns`, the transcript's whole width, is given where code blocks
// are drawn flush in column 1 (codeLayout.flush). `copy` puts a block's source on
// the clipboard; given, each block has a copy label, keyed by `keys`, a count
// shared by one drawing.
export type Ctx = {
  t: T
  width: number
  columns?: number
  copy?: (source: string, surface: RenderSurface) => Promise<unknown>
  keys?: { n: number }
}

// What a run of blocks draws to: rows to be placed under the current indent (`el`),
// or rows already laid out from column 1 (`out`: a flush code block, or the empty
// row before a spaced list item), which every indent passes up untouched.
type Seg = { el: RenderElement } | { out: RenderElement; gap?: true }

const drawn = (seg: Seg): RenderElement => ('el' in seg ? seg.el : seg.out)

// Places segments beside a gutter of `gutter` columns: each run of `el` rows in a
// row with the gutter, whose mark (`mark(true)`) only the first run carries. A
// mark with nothing of its own beside it (an empty item, an item opening with a
// flush code block) gets a row to itself.
function beside(ctx: Ctx, segs: Seg[], gutter: number, mark: (first: boolean) => RenderElement | null): Seg[] {
  const { Box } = ctx.t
  const out: Seg[] = []
  let run: RenderElement[] = []
  let first = true
  const close = (force = false) => {
    if (run.length === 0 && !(force && first && mark(true) !== null)) return
    out.push({
      el: (
        <Box flexDirection="row">
          <Box width={gutter} flexShrink={0}>
            {mark(first)}
          </Box>
          <Box flexDirection="column" flexGrow={1} flexShrink={1}>
            {run}
          </Box>
        </Box>
      ),
    })
    first = false
    run = []
  }
  for (const seg of segs) {
    if ('el' in seg) run.push(seg.el)
    else {
      close(!seg.gap)
      out.push(seg)
    }
  }
  close(true)
  return out
}

// A reply: its blocks beside the reply's gutter, Claude Code's `⏺` on the first
// block of a reply, flush code blocks in column 1.
export function reply(ctx: Ctx, list: Block[], gutter: number, bullet: boolean): RenderElement[] {
  const { Text } = ctx.t
  const mark = (first: boolean) => (bullet && first ? <Text color="text">⏺</Text> : null)
  return beside(ctx, segments(ctx, list, 0), gutter, mark).map(drawn)
}

// ---------------------------------------------------------------------------
// Inline runs

// The text of spans as drawn, for measuring: link icons included.
export function plain(spans: Span[]): string {
  let s = ''
  let href: string | undefined
  for (const span of spans) {
    if (span.wiki) s += wikiIcon
    else if (span.href !== undefined && span.href !== href) s += linkIcon(span.href)
    href = span.href
    s += span.text
  }
  return s
}

// Spans as Text runs: bold in purple, inline code in blue, links with
// render-markdown's icon in the link colour and clickable, wiki links with theirs.
export function runs(ctx: Ctx, spans: Span[], color?: string): RenderElement[] {
  const { Text, Link } = ctx.t
  const out: RenderElement[] = []
  let i = 0
  while (i < spans.length) {
    const span = spans[i]!
    if (span.href !== undefined) {
      const href = span.href
      let label = ''
      while (i < spans.length && spans[i]?.href === href) {
        label += spans[i]?.text ?? ''
        i += 1
      }
      out.push(
        <Text color={palette.link}>
          {linkIcon(href)}
          <Link href={href}>{label}</Link>
        </Text>,
      )
      continue
    }
    i += 1
    if (span.wiki) {
      out.push(<Text color={palette.link}>{wikiIcon + span.text}</Text>)
      continue
    }
    out.push(
      <Text
        color={span.code ? palette.inlineCode : span.bold ? palette.bold : color}
        bold={span.bold}
        italic={span.italic}
        strikethrough={span.strike}
      >
        {span.text}
      </Text>,
    )
  }
  return out
}

// ---------------------------------------------------------------------------
// Blocks

// Blocks as segments: a flush code block (where `columns` is given) passes up to
// column 1, a list places its items' segments beside its markers, anything else is
// a row at the current indent.
function segments(ctx: Ctx, list: Block[], depth: number): Seg[] {
  const out: Seg[] = []
  for (const block of list) {
    if (block.kind === 'code' && ctx.columns !== undefined)
      out.push({ out: codeBlock({ ...ctx, width: ctx.columns }, block.language, block.source) })
    else if (block.kind === 'list') out.push(...listSegments(ctx, block.ordered, block.items, depth))
    else out.push({ el: one(ctx, block, depth) })
  }
  return out
}

export function blocks(ctx: Ctx, list: Block[], depth = 0): RenderElement {
  const { Box } = ctx.t
  return <Box flexDirection="column">{segments(ctx, list, depth).map(drawn)}</Box>
}

function one(ctx: Ctx, block: Block, depth: number): RenderElement {
  const { Box, Text, Markdown } = ctx.t
  switch (block.kind) {
    case 'blank':
      return <Box height={1} />
    case 'paragraph':
      return <Text>{runs(ctx, parseInline(block.text))}</Text>
    case 'heading':
      return heading(ctx, block.level, block.text)
    case 'rule':
      return <Text color={palette.rule}>{ruleChar.repeat(Math.max(1, ctx.width))}</Text>
    case 'code':
      return codeBlock(ctx, block.language, block.source)
    case 'quote':
      return quote(ctx, block.lines, block.callout)
    case 'list':
      return blocks(ctx, [block], depth)
    case 'table':
      return table(ctx, block.header, block.align, block.rows) ?? <Markdown text={block.source} />
  }
}

// A heading: its `#` marks kept (the owner's render-markdown has no heading
// icons), in the level's colour, on a bar of the level's tint across the width.
function heading(ctx: Ctx, level: number, text: string): RenderElement {
  const { Box, Text } = ctx.t
  const { fg, bg } = palette.headings[Math.min(Math.max(level, 1), 6) - 1] ?? palette.headings[0]
  return (
    <Box width="100%" backgroundColor={bg}>
      <Text color={fg} bold backgroundColor={bg}>
        {'#'.repeat(level) + ' '}
        {runs(ctx, parseInline(text), fg)}
      </Text>
    </Box>
  )
}

const COPY = copyIcon + ' copy'

// A fenced block as render-markdown draws it with LazyVim's options (style full,
// width block, right_pad 1): one tinted block (codeLayout.width), the language's
// icon and name on the fence row with the copy label at its right, the code
// highlighted.
//
// What keeps it pastable (measured 2026-12-12 by selecting with the mouse in
// Claude Code's fullscreen view): the tint is the Box's own fill, which a copy
// leaves out, so no line gains trailing spaces; and a line wider than the block is
// drawn as Text, whose wrapped rows a copy joins back, where a Code element's
// wrapping puts a line break into the copy. Otherwise one Code for the whole
// source, so highlighting that spans lines (a string, a heredoc) stays right.
export function codeBlock(ctx: Ctx, language: string, source: string): RenderElement {
  const { Box, Text, Code, Button } = ctx.t
  const icon = languageIcon(language)
  const lang = language === '' ? undefined : language
  const lines = source.split('\n')
  const room = Math.max(1, ctx.width)
  const widest = Math.max(0, ...lines.map(line => cellWidth(line)))
  const copy = ctx.copy
  const key = ctx.keys === undefined ? undefined : `code:${(ctx.keys.n += 1)}`
  const name = language === '' ? 0 : cellWidth(icon.glyph) + 1 + cellWidth(language)
  // The Button keeps one column at its left for the pointer's bar; two more apart
  // from the name.
  const labelWidth = name + (copy && key ? 3 + cellWidth(COPY) : 0)
  const width = codeLayout.width === 'full' ? room : Math.min(room, Math.max(widest + 1, labelWidth))
  const label =
    labelWidth === 0 ? null : (
      <Box flexDirection="row" backgroundColor={palette.codeBg}>
        {name === 0 ? null : (
          <Text backgroundColor={palette.codeBg}>
            <Text color={icon.color}>{icon.glyph + ' '}</Text>
            <Text color={palette.codeLabel}>{language}</Text>
          </Text>
        )}
        <Box flexGrow={1} />
        {copy && key ? (
          <Button key={key} plain dimColor onPress={press => copy(source, press.surface)}>
            {COPY}
          </Button>
        ) : null}
      </Box>
    )
  const body =
    widest <= width ? (
      <Code source={source} language={lang} />
    ) : (
      lines.map(line =>
        line === '' ? (
          <Text> </Text>
        ) : cellWidth(line) <= width ? (
          <Code source={line} language={lang} />
        ) : (
          <Text backgroundColor={palette.codeBg}>{line}</Text>
        ),
      )
    )
  return (
    <Box flexDirection="column" width={width} flexShrink={0} backgroundColor={palette.codeBg}>
      {label}
      {body}
    </Box>
  )
}

// A block quote or callout. Each source line gets the bar, as in Neovim, where a
// wrapped line's continuation has none; a callout's first line is its icon and
// title, and its bar takes the callout's colour.
function quote(ctx: Ctx, lines: string[], callout?: { key: string; title: string }): RenderElement {
  const { Box, Text } = ctx.t
  const known = callout ? callouts[callout.key] : undefined
  const bar = known ? calloutColor(known.kind) : palette.quote
  const rows: RenderElement[] = []
  if (callout) {
    const title = known ? known.title : `[!${callout.key.toUpperCase()}]`
    rows.push(
      <Text>
        <Text color={bar}>{quoteIcon + ' '}</Text>
        <Text color={bar} bold={known !== undefined}>
          {title}
          {callout.title === '' ? '' : ' ' + callout.title}
        </Text>
      </Text>,
    )
  }
  for (const raw of lines) {
    // Nested quotes: one more bar per `>`.
    let line = raw
    let bars = quoteIcon + ' '
    while (/^ {0,3}>/.test(line)) {
      line = line.replace(/^ {0,3}> ?/, '')
      bars += quoteIcon + ' '
    }
    const item = /^(\s*)([-*+]|\d{1,9}[.)])\s+(.*)$/.exec(line)
    const content = item
      ? [
          <Text color={palette.bullet}>{(item[1] ?? '') + (/\d/.test(item[2] ?? '') ? item[2] : bullets[0]) + ' '}</Text>,
          ...runs(ctx, parseInline(item[3] ?? ''), palette.quote),
        ]
      : runs(ctx, parseInline(line), palette.quote)
    rows.push(
      <Box flexDirection="row">
        <Box flexShrink={0}>
          <Text color={bar}>{bars}</Text>
        </Box>
        <Text color={palette.quote}>{line === '' ? ' ' : content}</Text>
      </Box>,
    )
  }
  return <Box flexDirection="column">{rows}</Box>
}

// A list: render-markdown's bullet for the nesting level (● ○ ◆ ◇) in place of
// `-`, `*` or `+`, numbers as written, a checkbox shown as typed (the owner keeps
// render-markdown's checkbox drawing off) in the list colour.
function listSegments(ctx: Ctx, ordered: boolean, items: ListItem[], depth: number): Seg[] {
  const { Box, Text } = ctx.t
  const markers = items.map(item => (ordered ? item.marker : bullets[depth % bullets.length]))
  const markerWidth = Math.max(...markers.map(m => cellWidth(m ?? ''))) + 1
  const inner: Ctx = { ...ctx, width: Math.max(1, ctx.width - markerWidth) }
  const out: Seg[] = []
  items.forEach((item, n) => {
    const [first, ...rest] = item.blocks
    const leadIsParagraph = first?.kind === 'paragraph'
    const lead =
      first?.kind === 'paragraph' ? (
        <Text>
          {item.checkbox === undefined ? '' : <Text color={palette.checkbox}>{item.checkbox + ' '}</Text>}
          {runs(inner, parseInline(first.text))}
        </Text>
      ) : item.checkbox !== undefined ? (
        <Text color={palette.checkbox}>{item.checkbox}</Text>
      ) : null
    const body = leadIsParagraph ? rest : item.blocks
    const segs: Seg[] = lead === null ? [] : [{ el: lead }]
    segs.push(...segments(inner, body, depth + 1))
    if (item.spaced) out.push({ out: <Box height={1} />, gap: true })
    const mark = (isFirst: boolean) => (isFirst ? <Text color={palette.bullet}>{markers[n]}</Text> : null)
    out.push(...beside(ctx, segs, markerWidth, mark))
  })
  return out
}

function pad(text: string, width: number, align: Align): [string, string] {
  const room = Math.max(0, width - cellWidth(text))
  if (align === 'right') return [' '.repeat(room), '']
  if (align === 'center') return [' '.repeat(Math.floor(room / 2)), ' '.repeat(Math.ceil(room / 2))]
  return ['', ' '.repeat(room)]
}

// A pipe table with render-markdown's full border, its padded cells and
// alignment marks; the header's borders in the heading purple. A table too wide
// for the columns falls back to Claude Code's own drawing (undefined).
function table(ctx: Ctx, header: string[], align: Align[], rows: string[][]): RenderElement | undefined {
  const { Box, Text } = ctx.t
  const head = header.map(cell => parseInline(cell))
  const body = rows.map(row => row.map(cell => parseInline(cell)))
  const widths = head.map((cell, c) =>
    Math.max(1, cellWidth(plain(cell)), ...body.map(row => cellWidth(plain(row[c] ?? [])))),
  )
  const total = widths.reduce((a, w) => a + w + 3, 1)
  if (total > ctx.width) return undefined

  const B = tableBorder
  const line = (marks: readonly string[], color: string, delimiter = false) => (
    <Text color={color}>
      {marks[0] +
        widths
          .map((w, c) => {
            const fill = B.horizontal.repeat(w + 2)
            if (!delimiter) return fill
            const a = align[c]
            const left = a === 'left' || a === 'center' ? '━' : B.horizontal
            const right = a === 'right' || a === 'center' ? '━' : B.horizontal
            return left + B.horizontal.repeat(w) + right
          })
          .join(marks[1]) +
        marks[2]}
    </Text>
  )
  const row = (cells: Span[][], color: string) => (
    <Text wrap="truncate-end">
      {cells.map((cell, c) => {
        const [before, after] = pad(plain(cell), widths[c] ?? 0, align[c] ?? 'none')
        return [
          <Text color={color}>{B.vertical + ' ' + before}</Text>,
          ...runs(ctx, cell),
          <Text>{after + ' '}</Text>,
        ]
      })}
      <Text color={color}>{B.vertical}</Text>
    </Text>
  )
  return (
    <Box flexDirection="column">
      {line(B.top, palette.tableHead)}
      {row(head, palette.tableHead)}
      {line(B.mid, palette.tableHead, true)}
      {body.map(cells => row(cells, palette.tableRow))}
      {line(B.bottom, palette.tableRow)}
    </Box>
  )
}
