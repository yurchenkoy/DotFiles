// A small markdown reader for Claude's replies: the blocks and inline marks
// render-markdown draws (headings, fenced code, rules, quotes and callouts, lists
// with checkboxes, pipe tables, paragraphs; bold, italic, strikethrough, inline
// code, links, wiki links, bare URLs). Not a full CommonMark parser: what it does
// not know stays as written text, which is what Neovim shows for it too.

export type Span = {
  text: string
  bold?: true
  italic?: true
  strike?: true
  code?: true
  href?: string
  wiki?: true
}

export type Align = 'left' | 'center' | 'right' | 'none'

export type ListItem = { marker: string; checkbox?: string; spaced: boolean; blocks: Block[] }

export type Block =
  | { kind: 'blank' }
  | { kind: 'heading'; level: number; text: string }
  | { kind: 'paragraph'; text: string }
  | { kind: 'code'; language: string; source: string }
  | { kind: 'rule' }
  | { kind: 'quote'; lines: string[]; callout?: { key: string; title: string } }
  | { kind: 'list'; ordered: boolean; items: ListItem[] }
  | { kind: 'table'; header: string[]; align: Align[]; rows: string[][]; source: string }

const FENCE = /^ {0,3}(`{3,}|~{3,})\s*([^`\s]*)[^`]*$/
const HEADING = /^ {0,3}(#{1,6})(?:\s+(.*?))?(?:\s+#+)?\s*$/
const RULE = /^ {0,3}([-*_])(?:\s*\1){2,}\s*$/
const QUOTE = /^ {0,3}>/
const ITEM = /^(\s*)([-*+]|\d{1,9}[.)])(\s+|$)(.*)$/
const DELIMITER = /^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$/
const CALLOUT = /^\[!(\w+)\][+-]?\s*(.*)$/

function indentOf(line: string): number {
  let n = 0
  for (const ch of line) {
    if (ch === ' ') n += 1
    else if (ch === '\t') n += 4 - (n % 4)
    else break
  }
  return n
}

// The line with `n` columns of leading whitespace taken off (tabs counted to 4).
function dedent(line: string, n: number): string {
  let col = 0
  let i = 0
  while (i < line.length && col < n && (line[i] === ' ' || line[i] === '\t')) {
    col += line[i] === '\t' ? 4 - (col % 4) : 1
    i += 1
  }
  return line.slice(i)
}

// A match group, or the empty string where the group took no part.
function g(m: RegExpExecArray, n: number): string {
  return m[n] ?? ''
}

function isBlank(line: string): boolean {
  return line.trim() === ''
}

function isTableStart(lines: string[], i: number): boolean {
  const head = lines[i]
  const delim = lines[i + 1]
  if (head === undefined || delim === undefined) return false
  if (!head.includes('|') || !DELIMITER.test(delim) || !delim.includes('-')) return false
  return splitRow(head).length === splitRow(delim).length
}

// Starts a block of its own, so a paragraph or a lazy list line ends before it.
function startsBlock(lines: string[], i: number): boolean {
  const line = lines[i] ?? ''
  return (
    FENCE.test(line) ||
    HEADING.test(line) ||
    RULE.test(line) ||
    QUOTE.test(line) ||
    ITEM.test(line) ||
    isTableStart(lines, i)
  )
}

export function splitRow(line: string): string[] {
  let s = line.trim()
  if (s.startsWith('|')) s = s.slice(1)
  if (s.endsWith('|') && !s.endsWith('\\|')) s = s.slice(0, -1)
  const cells: string[] = []
  let cell = ''
  let ticks = 0
  for (let i = 0; i < s.length; i += 1) {
    const ch = s[i]
    if (ch === '\\' && s[i + 1] === '|') {
      cell += '|'
      i += 1
    } else if (ch === '`') {
      let run = 0
      while (s[i + run] === '`') run += 1
      ticks = ticks === 0 ? run : ticks === run ? 0 : ticks
      cell += '`'.repeat(run)
      i += run - 1
    } else if (ch === '|' && ticks === 0) {
      cells.push(cell.trim())
      cell = ''
    } else {
      cell += ch
    }
  }
  cells.push(cell.trim())
  return cells
}

function alignOf(cell: string): Align {
  const c = cell.trim()
  const left = c.startsWith(':')
  const right = c.endsWith(':')
  return left && right ? 'center' : right ? 'right' : left ? 'left' : 'none'
}

export function parseBlocks(text: string): Block[] {
  return parseLines(text.replace(/\r\n?/g, '\n').split('\n'))
}

function parseLines(lines: string[]): Block[] {
  const blocks: Block[] = []
  const at = (k: number): string => lines[k] ?? ''
  const blank = () => {
    if (blocks.length > 0 && blocks[blocks.length - 1]?.kind !== 'blank') blocks.push({ kind: 'blank' })
  }
  let i = 0
  while (i < lines.length) {
    const line = at(i)

    if (isBlank(line)) {
      blank()
      i += 1
      continue
    }

    const fence = FENCE.exec(line)
    if (fence) {
      const mark = g(fence, 1)
      const indent = indentOf(line)
      const body: string[] = []
      i += 1
      while (i < lines.length) {
        const close = at(i).trim()
        if (close.startsWith(mark.charAt(0).repeat(mark.length)) && /^(`+|~+)$/.test(close) && close.charAt(0) === mark.charAt(0)) {
          i += 1
          break
        }
        body.push(dedent(at(i), indent))
        i += 1
      }
      blocks.push({ kind: 'code', language: g(fence, 2).toLowerCase(), source: body.join('\n') })
      continue
    }

    const heading = HEADING.exec(line)
    if (heading) {
      blocks.push({ kind: 'heading', level: g(heading, 1).length, text: g(heading, 2) })
      i += 1
      continue
    }

    if (RULE.test(line)) {
      blocks.push({ kind: 'rule' })
      i += 1
      continue
    }

    if (QUOTE.test(line)) {
      const quoted: string[] = []
      while (i < lines.length && QUOTE.test(at(i))) {
        quoted.push(at(i).replace(/^ {0,3}> ?/, ''))
        i += 1
      }
      const callout = CALLOUT.exec(quoted[0] ?? '')
      if (callout) {
        const key = g(callout, 1).toLowerCase()
        blocks.push({ kind: 'quote', lines: quoted.slice(1), callout: { key, title: g(callout, 2) } })
      } else {
        blocks.push({ kind: 'quote', lines: quoted })
      }
      continue
    }

    if (isTableStart(lines, i)) {
      const header = splitRow(line)
      const align = splitRow(at(i + 1)).map(alignOf)
      const source = [line, at(i + 1)]
      const rows: string[][] = []
      i += 2
      while (i < lines.length && !isBlank(at(i)) && at(i).includes('|')) {
        const row = splitRow(at(i))
        while (row.length < header.length) row.push('')
        rows.push(row.slice(0, header.length))
        source.push(at(i))
        i += 1
      }
      blocks.push({ kind: 'table', header, align, rows, source: source.join('\n') })
      continue
    }

    const item = ITEM.exec(line)
    if (item) {
      const ordered = /\d/.test(g(item, 2))
      const items: ListItem[] = []
      let spacedNext = false
      while (i < lines.length) {
        const m = ITEM.exec(at(i))
        if (!m || /\d/.test(g(m, 2)) !== ordered) break
        const base = indentOf(g(m, 1))
        if (items.length > 0 && base >= 4) break
        const gap = g(m, 3).length
        const content = base + g(m, 2).length + (gap >= 1 && gap <= 4 && g(m, 4) !== '' ? gap : 1)
        const body: string[] = [g(m, 4)]
        i += 1
        while (i < lines.length) {
          const next = at(i)
          if (isBlank(next)) {
            // A blank line stays in the item only when the item goes on after it.
            let j = i
            while (j < lines.length && isBlank(at(j))) j += 1
            if (j < lines.length && indentOf(at(j)) >= content) {
              for (; i < j; i += 1) body.push('')
              continue
            }
            break
          }
          if (indentOf(next) >= content) {
            body.push(dedent(next, content))
            i += 1
            continue
          }
          // A lazy continuation of the item's paragraph.
          const last = body[body.length - 1]
          if (last !== undefined && !isBlank(last) && !startsBlock(lines, i)) {
            body.push(next.trim())
            i += 1
            continue
          }
          break
        }
        let checkbox: string | undefined
        const box = /^\[([ xX\-])\]\s+/.exec(body[0] ?? '')
        if (box) {
          checkbox = `[${g(box, 1)}]`
          body[0] = (body[0] ?? '').slice(g(box, 0).length)
        }
        items.push({ marker: g(m, 2), checkbox, spaced: spacedNext, blocks: trim(parseLines(body)) })
        // Blank lines between this item and the next one of the same list.
        let j = i
        while (j < lines.length && isBlank(at(j))) j += 1
        const following = j < lines.length ? ITEM.exec(at(j)) : null
        if (j > i && following && /\d/.test(g(following, 2)) === ordered && indentOf(g(following, 1)) < 4) {
          spacedNext = true
          i = j
        } else {
          spacedNext = false
        }
      }
      blocks.push({ kind: 'list', ordered, items })
      continue
    }

    const para: string[] = [line.trim()]
    i += 1
    while (i < lines.length && !isBlank(at(i)) && !startsBlock(lines, i)) {
      para.push(at(i).trim())
      i += 1
    }
    blocks.push({ kind: 'paragraph', text: para.join('\n') })
  }
  return trim(blocks)
}

function trim(blocks: Block[]): Block[] {
  let start = 0
  let end = blocks.length
  while (start < end && blocks[start]?.kind === 'blank') start += 1
  while (end > start && blocks[end - 1]?.kind === 'blank') end -= 1
  return blocks.slice(start, end)
}

// ---------------------------------------------------------------------------
// Inline marks

type Style = Omit<Span, 'text'>

const PUNCT = /[!-/:-@[-`{-~]/
const URL = /^https?:\/\/[^\s<>()]*(?:\([^\s<>()]*\)[^\s<>()]*)*[^\s<>().,;:!?'"\]*_~]/

function isWordChar(ch: string | undefined): boolean {
  return ch !== undefined && /[\p{L}\p{N}]/u.test(ch)
}

// Where the closing `delim` of an emphasis opened at `from` is, or -1.
function closing(s: string, delim: string, from: number): number {
  let i = from
  while (i < s.length) {
    if (s[i] === '\\') {
      i += 2
      continue
    }
    if (s[i] === '`') {
      let run = 0
      while (s[i + run] === '`') run += 1
      const end = s.indexOf('`'.repeat(run), i + run)
      i = end === -1 ? i + run : end + run
      continue
    }
    if (s.startsWith(delim, i) && i > from && !/\s/.test(s.charAt(i - 1))) {
      const after = s[i + delim.length]
      const single = delim.length === 1
      // A single `*` that is half of `**` belongs to a bold run, not to this one.
      if (single && after === delim) {
        i += 2
        continue
      }
      if (delim[0] === '_' && isWordChar(after)) {
        i += delim.length
        continue
      }
      return i
    }
    i += 1
  }
  return -1
}

export function parseInline(s: string, style: Style = {}): Span[] {
  const out: Span[] = []
  let text = ''
  const flush = () => {
    if (text !== '') out.push({ ...style, text })
    text = ''
  }
  let i = 0
  while (i < s.length) {
    const ch = s[i]

    if (ch === '\\' && i + 1 < s.length && PUNCT.test(s.charAt(i + 1))) {
      text += s[i + 1]
      i += 2
      continue
    }

    if (ch === '`') {
      let run = 0
      while (s[i + run] === '`') run += 1
      const end = s.indexOf('`'.repeat(run), i + run)
      if (end !== -1 && s[end + run] !== '`') {
        flush()
        let code = s.slice(i + run, end).replace(/\n/g, ' ')
        if (code.length > 2 && code.startsWith(' ') && code.endsWith(' ')) code = code.slice(1, -1)
        out.push({ ...style, text: code, code: true })
        i = end + run
        continue
      }
      text += '`'.repeat(run)
      i += run
      continue
    }

    if (s.startsWith('[[', i)) {
      const end = s.indexOf(']]', i + 2)
      if (end !== -1 && !s.slice(i + 2, end).includes('\n')) {
        flush()
        const inner = s.slice(i + 2, end)
        const bar = inner.indexOf('|')
        out.push({ ...style, text: bar === -1 ? inner : inner.slice(bar + 1), wiki: true })
        i = end + 2
        continue
      }
    }

    if (ch === '[' || (ch === '!' && s[i + 1] === '[')) {
      const open = ch === '!' ? i + 1 : i
      let depth = 0
      let close = -1
      for (let j = open; j < s.length; j += 1) {
        if (s[j] === '\\') {
          j += 1
          continue
        }
        if (s[j] === '[') depth += 1
        else if (s[j] === ']') {
          depth -= 1
          if (depth === 0) {
            close = j
            break
          }
        }
      }
      if (close !== -1 && s[close + 1] === '(') {
        const m = /^\(\s*<?([^\s)>]*)>?(?:\s+["'(].*?["')])?\s*\)/.exec(s.slice(close + 1))
        if (m) {
          flush()
          const href = m[1]
          const label = s.slice(open + 1, close)
          for (const span of parseInline(label === '' ? (href ?? '') : label, style)) out.push({ ...span, href })
          i = close + 1 + m[0].length
          continue
        }
      }
    }

    if (ch === '<') {
      const m = /^<((?:https?|mailto):[^\s>]+)>/.exec(s.slice(i))
      if (m) {
        flush()
        out.push({ ...style, text: (m[1] ?? '').replace(/^mailto:/, ''), href: m[1] ?? '' })
        i += m[0].length
        continue
      }
    }

    if ((ch === 'h' || ch === 'H') && !isWordChar(s[i - 1])) {
      const m = URL.exec(s.slice(i))
      if (m) {
        flush()
        out.push({ ...style, text: m[0], href: m[0] })
        i += m[0].length
        continue
      }
    }

    if (ch === '~' && s[i + 1] === '~') {
      const end = closing(s, '~~', i + 2)
      if (end !== -1 && end > i + 2) {
        flush()
        out.push(...parseInline(s.slice(i + 2, end), { ...style, strike: true }))
        i = end + 2
        continue
      }
    }

    if (ch === '*' || ch === '_') {
      const double = s[i + 1] === ch
      const delim = double ? ch + ch : ch
      const after = s[i + delim.length]
      const leftFlanking = after !== undefined && !/\s/.test(after)
      const intraword = ch === '_' && isWordChar(s[i - 1])
      if (leftFlanking && !intraword) {
        // `***x***`: bold around italic.
        if (double && s[i + 2] === ch) {
          const end = closing(s, ch + ch + ch, i + 3)
          if (end !== -1) {
            flush()
            out.push(...parseInline(s.slice(i + 3, end), { ...style, bold: true, italic: true }))
            i = end + 3
            continue
          }
        }
        const end = closing(s, delim, i + delim.length)
        if (end !== -1) {
          flush()
          const inner = double ? { ...style, bold: true as const } : { ...style, italic: true as const }
          out.push(...parseInline(s.slice(i + delim.length, end), inner))
          i = end + delim.length
          continue
        }
      }
      text += delim
      i += delim.length
      continue
    }

    text += ch
    i += 1
  }
  flush()
  return out
}

// ---------------------------------------------------------------------------
// Display width in terminal cells: wide East Asian letters and most emoji take
// two, combining marks and joiners none. Nerd Font glyphs (private use) take one.

export function cellWidth(s: string): number {
  let w = 0
  for (const ch of s) {
    const cp = ch.codePointAt(0) ?? 0
    if (cp === 0x200d || (cp >= 0x300 && cp <= 0x36f) || (cp >= 0xfe00 && cp <= 0xfe0f)) continue
    if (
      (cp >= 0x1100 && cp <= 0x115f) ||
      (cp >= 0x2e80 && cp <= 0xa4cf) ||
      (cp >= 0xac00 && cp <= 0xd7a3) ||
      (cp >= 0xf900 && cp <= 0xfaff) ||
      (cp >= 0xfe30 && cp <= 0xfe4f) ||
      (cp >= 0xff00 && cp <= 0xff60) ||
      (cp >= 0xffe0 && cp <= 0xffe6) ||
      (cp >= 0x1f300 && cp <= 0x1f64f) ||
      (cp >= 0x1f900 && cp <= 0x1f9ff) ||
      (cp >= 0x20000 && cp <= 0x3fffd)
    ) {
      w += 2
    } else {
      w += 1
    }
  }
  return w
}
