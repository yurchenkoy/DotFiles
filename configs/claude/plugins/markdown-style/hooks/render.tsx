import type { ElementTable, RenderElement } from 'claude-code'

import { cellWidth, parseInline } from './markdown'
import type { Align, Block, ListItem, Span } from './markdown'
import {
  bullets,
  calloutColor,
  callouts,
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
// has (the transcript's width less the reply's two-column gutter).
export type Ctx = { t: T; width: number }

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

export function blocks(ctx: Ctx, list: Block[], depth = 0): RenderElement {
  const { Box } = ctx.t
  return <Box flexDirection="column">{list.map(block => one(ctx, block, depth))}</Box>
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
      return list(ctx, block.ordered, block.items, depth)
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

// A fenced block as render-markdown draws it with LazyVim's options (style full,
// width block, right_pad 1): the language's icon and name on the fence row, the
// code highlighted, as wide as its longest line.
export function codeBlock(ctx: Ctx, language: string, source: string): RenderElement {
  const { Box, Text, Code } = ctx.t
  const icon = languageIcon(language)
  const label = language === '' ? '' : `${icon.glyph} ${language}`
  const lang = language === '' ? undefined : language
  // Ragged right edge: each line is tinted only as far as its own text, so a
  // selection copies no padding (a space after a trailing backslash breaks a shell
  // continuation).
  return (
    <Box flexDirection="column" alignItems="flex-start">
      <Box backgroundColor={palette.codeBg}>
        <Text backgroundColor={palette.codeBg}>
          {label === '' ? ' ' : <Text color={icon.color}>{icon.glyph + ' '}</Text>}
          {label === '' ? '' : <Text color={palette.codeLabel}>{language}</Text>}
        </Text>
      </Box>
      {source.split('\n').map(line =>
        line === '' ? (
          <Text> </Text>
        ) : (
          <Box flexDirection="row">
            <Box backgroundColor={palette.codeBg} width={cellWidth(line)} flexShrink={1}>
              <Code source={line} language={lang} />
            </Box>
          </Box>
        ),
      )}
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
function list(ctx: Ctx, ordered: boolean, items: ListItem[], depth: number): RenderElement {
  const { Box, Text } = ctx.t
  const markers = items.map(item => (ordered ? item.marker : bullets[depth % bullets.length]))
  const markerWidth = Math.max(...markers.map(m => cellWidth(m ?? ''))) + 1
  const inner: Ctx = { ...ctx, width: Math.max(1, ctx.width - markerWidth) }
  return (
    <Box flexDirection="column">
      {items.map((item, n) => {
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
        return (
          <Box flexDirection="row" marginTop={item.spaced ? 1 : 0}>
            <Box width={markerWidth} flexShrink={0}>
              <Text color={palette.bullet}>{markers[n]}</Text>
            </Box>
            <Box flexDirection="column" flexGrow={1} flexShrink={1}>
              {lead}
              {body.length > 0 ? blocks(inner, body, depth + 1) : null}
            </Box>
          </Box>
        )
      })}
    </Box>
  )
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
