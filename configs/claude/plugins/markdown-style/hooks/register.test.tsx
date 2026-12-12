import { describe, expect, test } from 'claude-code/testing'

import { cellWidth, parseBlocks, parseInline } from './markdown'
import { palette } from './palette'

const PLUGIN = 'markdown-style'

const SAMPLE = [
  '## Plan',
  '',
  'Some **bold**, *italic*, `code` and a [link](https://github.com/acme/app).',
  '',
  '- one',
  '  - nested',
  '- [ ] task',
  '',
  '1. first',
  '2. second',
  '',
  '> [!WARNING]',
  '> Careful here.',
  '',
  '> plain quote',
  '',
  '| Name | Size |',
  '| :--- | ---: |',
  '| a | 1 |',
  '',
  '```ts',
  'const x = 1',
  '```',
  '',
  '---',
].join('\n')

function message(text: string, columns = 100) {
  return {
    plugin: PLUGIN,
    component: 'AssistantMessage',
    props: { text, isFirstOfReply: true },
    viewport: { columns, rows: 40 },
  } as const
}

describe('the parser', () => {
  test('reads the blocks Claude writes', async () => {
    const kinds = parseBlocks(SAMPLE)
      .filter(b => b.kind !== 'blank')
      .map(b => b.kind)
    expect(kinds).toEqual(['heading', 'paragraph', 'list', 'list', 'quote', 'quote', 'table', 'code', 'rule'])
  })

  test('nests lists and keeps checkboxes as written', async () => {
    const [list] = parseBlocks('- one\n  - nested\n- [ ] task')
    expect(list?.kind).toBe('list')
    if (list?.kind !== 'list') return
    expect(list.items.map(i => i.checkbox)).toEqual([undefined, '[ ]'])
    expect(list.items[0]?.blocks.map(b => b.kind)).toEqual(['paragraph', 'list'])
  })

  test('reads a callout and its title', async () => {
    const [quote] = parseBlocks('> [!NOTE] Heads up\n> body')
    expect(quote).toEqual({ kind: 'quote', lines: ['body'], callout: { key: 'note', title: 'Heads up' } })
  })

  test('marks inline runs, and leaves snake_case and lone stars alone', async () => {
    expect(parseInline('a **b** *c* `d` ~~e~~')).toEqual([
      { text: 'a ' },
      { text: 'b', bold: true },
      { text: ' ' },
      { text: 'c', italic: true },
      { text: ' ' },
      { text: 'd', code: true },
      { text: ' ' },
      { text: 'e', strike: true },
    ])
    expect(parseInline('snake_case_name and 2 * 3 * 4')).toEqual([{ text: 'snake_case_name and 2 * 3 * 4' }])
  })

  test('reads links, bare URLs and wiki links', async () => {
    expect(parseInline('[x](https://a.io) https://b.io/p. [[note|alias]]')).toEqual([
      { text: 'x', href: 'https://a.io' },
      { text: ' ' },
      { text: 'https://b.io/p', href: 'https://b.io/p' },
      { text: '. ' },
      { text: 'alias', wiki: true },
    ])
  })

  test('an unclosed fence (a reply still streaming) is code to the end', async () => {
    expect(parseBlocks('```py\nprint(1)')).toEqual([{ kind: 'code', language: 'py', source: 'print(1)' }])
  })

  test('measures wide letters as two cells', async () => {
    expect(cellWidth('ab')).toBe(2)
    expect(cellWidth('日本')).toBe(4)
  })
})

describe('the drawing', () => {
  test('draws a heading on its bar with its marks and colour', async $ => {
    const ui = await $.ui.mount({ ...message('### Three'), surface: 'terminal' })
    const bars = await ui.findAll({ type: 'Box', text: '### Three' })
    expect(bars.at(-1)?.props.backgroundColor).toBe(palette.headings[2]?.bg)
    const text = await ui.find({ type: 'Text', text: /^### Three$/ })
    expect(text?.props.color).toBe(palette.headings[2]?.fg)
    await ui.unmount()
  })

  test('draws every element of a full reply on the terminal', async $ => {
    const ui = await $.ui.mount({ ...message(SAMPLE), surface: 'terminal' })
    const bold = await ui.find({ type: 'Text', text: /^bold$/ })
    expect(bold?.props.color).toBe(palette.bold)
    expect((await ui.find({ type: 'Text', text: /^code$/ }))?.props.color).toBe(palette.inlineCode)
    expect(await ui.find({ type: 'Link', text: 'link' })).toBeDefined()
    expect(await ui.find({ type: 'Text', text: /^\u{25cf}/u })).toBeDefined()
    expect(await ui.find({ type: 'Text', text: /^\u{25cb}/u })).toBeDefined()
    expect((await ui.find({ type: 'Text', text: /^\[ \] $/ }))?.props.color).toBe(palette.checkbox)
    expect((await ui.findAll({ type: 'Text', text: /Warning$/ })).at(-1)?.props.color).toBe(palette.callout.warn)
    expect(await ui.find({ type: 'Text', text: /┌─+┬─+┐/ })).toBeDefined()
    expect(await ui.find({ type: 'Code', text: 'const x = 1' })).toBeDefined()
    expect(await ui.find({ type: 'Text', text: /^─+$/ })).toBeDefined()
    await ui.unmount()
  })

  test('a table too wide for the columns falls back to Claude Code’s own drawing', async $ => {
    const wide = `| ${'a'.repeat(60)} | ${'b'.repeat(60)} |\n| --- | --- |\n| 1 | 2 |`
    const ui = await $.ui.mount({ ...message(wide, 80), surface: 'terminal' })
    expect(await ui.find({ type: 'Markdown' })).toBeDefined()
    await ui.unmount()
  })

  test('leaves other surfaces to their own drawing', async $ => {
    for (const surface of ['desktop', 'vscode', 'mobile'] as const) {
      const ui = await $.ui.mount({ ...message('## Plan'), surface })
      expect(await ui.find({ type: 'Box', text: '## Plan' })).toBeUndefined()
      await ui.unmount()
    }
  })
})

describe('the gutter and your prompts', () => {
  test('a reply opens with Claude Code’s bullet and the text two columns in', async $ => {
    const first = await $.ui.mount({ ...message('Hi'), surface: 'terminal' })
    expect(await first.find({ type: 'Text', text: /^⏺$/u })).toBeDefined()
    await first.unmount()
    const later = await $.ui.mount({
      ...message('Hi'),
      props: { text: 'Hi', isFirstOfReply: false },
      surface: 'terminal',
    })
    expect(await later.find({ type: 'Text', text: /^⏺$/u })).toBeUndefined()
    await later.unmount()
  })

  test('your own prompt is drawn on the view’s tint, other rows as Claude Code draws them', async $ => {
    const row = (kind: 'composer' | 'task-notification') =>
      ({
        plugin: PLUGIN,
        component: 'UserMessage',
        surface: 'terminal',
        props: { text: 'fix it', origin: { kind }, isExpanded: false },
      }) as const
    const own = await $.ui.mount(row('composer'))
    const bars = await own.findAll({ type: 'Box', text: 'fix it' })
    expect(bars.some(b => b.props.backgroundColor === palette.prompt)).toBe(true)
    await own.unmount()
    const other = await $.ui.mount(row('task-notification'))
    const plain = await other.findAll({ type: 'Box', text: 'fix it' })
    expect(plain.some(b => b.props.backgroundColor === palette.prompt)).toBe(false)
    await other.unmount()
  })
})

describe('code blocks you can paste', () => {
  const fence = (language: string, source: string) => '```' + language + '\n' + source + '\n```'

  test('a block sits in column 1, out of the reply’s indent and a list’s', async $ => {
    const text = `Run:\n\n${fence('bash', 'ls -la')}\n\n1. then\n\n   ${fence('', 'git status')}`
    const ui = await $.ui.mount({ ...message(text), surface: 'terminal' })
    const rows = await ui.findAll({ type: 'Box', text: /ls -la/ })
    // No Box holding the code is a row with a gutter beside it.
    expect(rows.some(b => b.props.flexDirection === 'row' && b.text.includes('⏺'))).toBe(false)
    const nested = await ui.findAll({ type: 'Box', text: /git status/ })
    expect(nested.some(b => b.props.flexDirection === 'row' && /^1\./.test(b.text))).toBe(false)
    expect(await ui.find({ type: 'Text', text: /^then$/ })).toBeDefined()
    await ui.unmount()
  })

  test('the tint is the block’s own fill, as wide as its longest line plus one', async $ => {
    const line = `    return '${'x'.repeat(30)}'`
    const ui = await $.ui.mount({ ...message(fence('python', `def f():\n${line}`)), surface: 'terminal' })
    const block = (await ui.findAll({ type: 'Box', text: /return/ })).find(b => b.props.backgroundColor === palette.codeBg)
    expect(block?.props.width).toBe(cellWidth(line) + 1)
    expect(await ui.find({ type: 'Code', text: `def f():\n${line}` })).toBeDefined()
    await ui.unmount()
  })

  test('a bare fence gets the copy label, not a lone tinted cell', async $ => {
    const ui = await $.ui.mount({ ...message(fence('', 'git log --oneline -3')), surface: 'terminal' })
    const button = await ui.find({ type: 'Button', key: 'code:1' })
    expect(button?.text).toContain('copy')
    await ui.unmount()
  })

  test('the copy label puts the source on the clipboard as written', async ($, on) => {
    const copied: string[] = []
    on('ui.copy', (_$, e) => {
      copied.push(e.text)
      return { value: { isCopied: true } }
    })
    const source = 'docker run --rm \\\n  -v "$PWD":/w \\\n  alpine ls'
    const ui = await $.ui.mount({ ...message(`Two:\n\n${fence('sh', 'echo one')}\n\n${fence('bash', source)}`), surface: 'terminal' })
    await ui.press({ key: 'code:2' })
    expect(copied).toEqual([source])
    await ui.unmount()
  })

  test('a line wider than the room is Text, which a copy joins back, the rest stays highlighted', async $ => {
    const long = 'echo ' + 'x'.repeat(120)
    const ui = await $.ui.mount({ ...message(fence('zsh', `${long}\nprint done`), 80), surface: 'terminal' })
    expect(await ui.find({ type: 'Text', text: long })).toBeDefined()
    expect(await ui.find({ type: 'Code', text: 'print done' })).toBeDefined()
    await ui.unmount()
  })
})
