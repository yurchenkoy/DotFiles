import { expect, mock, test } from 'claude-code/testing'
import type { AgentInfo, On, PromptChangeInput, TurnStepChunk } from 'claude-code'

const FILE = '/tmp/live.json'

// The test's hooks are the bottom of each chain: record what the mod writes, and
// stand in for the model with a response of thinking, text and a tool call.
function world(
  on: On,
  env: Record<string, string> = { CLAUDE_READER_LIVE: FILE },
  beforeStop: () => Promise<unknown> = async () => {},
  response: (TurnStepChunk | (() => void))[] = [
    { kind: 'thinking', index: 0, text: 'hm' },
    { kind: 'text', index: 1, text: 'Hello ' },
    { kind: 'text', index: 1, text: 'there.' },
    { kind: 'tool', index: 2, id: 'toolu_1', name: 'Bash' },
    () => beforeStop(),
    { kind: 'stop', stopReason: 'tool_use', usage: null },
  ],
) {
  const writes: { path: string; live: any }[] = []
  // What a tool call comes to: at once, unless the test has it take its time.
  let run: (tool: string) => { result: string } | Promise<{ result: string }> = () => ({ result: 'ok' })
  mock.env(on, env)
  on('fs.write', (_$, e) => {
    writes.push({ path: e.path, live: JSON.parse(e.text) })
    return { value: undefined }
  })
  on('classic.SessionStart', () => ({}))
  on('classic.PermissionRequest', () => ({}))
  on('tool.check', () => ({ decision: 'ask' }))
  on('tool.run', (_$, e) => run(String(e.tool)))
  on('turn.start', (_$, e) => ({ turnId: e.turnId }))
  on('turn.complete', (_$, e) => ({ text: e.answer }))
  on('turn.step', async function* (_$, e) {
    for (const chunk of response) {
      if (typeof chunk === 'function') await chunk()
      else yield chunk
    }
    return { turnId: e.turnId, index: e.index, answer: 'Hello there.', toolUses: [], stopReason: 'tool_use', usage: null }
  })
  return {
    writes,
    last: () => writes[writes.length - 1]!.live,
    runTools: (how: typeof run) => {
      run = how
    },
  }
}

const step = { index: 0, model: 'test', messageCount: 1 }

// Raise `prompt.change` as the engine does. (A test's `$` runs it through the hooks
// like any event, but its types only list the events a plugin may call.)
function change($: unknown, text: string, kind: 'history' | 'clear' | 'engine'): Promise<unknown> {
  const e = { text, cursor: text.length, origin: { kind } } as PromptChangeInput
  return ($ as { prompt: { change(e: PromptChangeInput): Promise<unknown> } }).prompt.change(e)
}
const done = { answer: 'Hello there.', durationMs: 1, isAborted: false, reason: 'answer' } as const

// An agent as `$.agent.list()` gives it, just started.
function agent(id: string, over: { status?: AgentInfo['status']; name?: string; label?: string } = {}): AgentInfo {
  const info: AgentInfo = {
    id,
    description: `task ${id}`,
    type: 'general-purpose',
    status: over.status ?? 'running',
    kind: 'local_agent',
    taskStatus: 'running',
    label: over.label ?? `task ${id}`,
    startTime: Date.now(),
    cwd: '/',
    tokenCount: 0,
    tokenSamples: [],
    hasRow: true,
  }
  if (over.name !== undefined) info.name = over.name
  return info
}
const spawn = {
  tool_use_id: 'toolu_a',
  prompt: 'look',
  description: 'look',
  subagentType: 'general-purpose',
  provider: { plugin: 'engine', tier: 'core' },
  parentModel: 'test',
  background: true,
  fork: false,
} as const
// What the terminal says of its layout with every drawing.
const fullscreen = { columns: 80, rows: 10, isFullscreen: true } as const
const classic = { columns: 80, rows: 7, isFullscreen: false } as const
const underlay = (rows: number) =>
  ({
    surface: 'terminal',
    component: 'Underlay',
    requestId: 'site:underlay',
    plugin: 'nvim-reader',
    props: { columns: 80, rows, isWorking: false, view: {} },
  }) as const

test('mirrors the transcript path, the turn state and the streamed text', async ($, on) => {
  const { writes, last } = world(on)

  await $.classic.SessionStart({ source: 'startup', transcript_path: '/t/one.jsonl' })
  expect(writes[0]!.path).toBe(FILE)
  expect(last()).toMatchObject({ v: 1, transcriptPath: '/t/one.jsonl', state: 'idle', blocks: [] })

  await $.turn.start({ text: 'say hi', turnId: 't1' })
  expect(last()).toMatchObject({ state: 'running', turnId: 't1', prompt: 'say hi' })

  const chunks = []
  for await (const chunk of $.turn.step({ ...step, turnId: 't1' })) chunks.push(chunk.kind)
  expect(chunks).toEqual(['thinking', 'text', 'text', 'tool', 'stop'])

  await $.turn.complete({ ...done, turnId: 't1' })
  // The finished response's text stays until the next turn: its transcript row may
  // not be written yet.
  expect(last()).toMatchObject({ state: 'idle', blocks: [{ index: 1, text: 'Hello there.' }] })
  expect(last().startedAt).toBeGreaterThan(0)
  const seqs = writes.map(w => w.live.seq)
  expect(seqs).toEqual([...seqs].sort((a, b) => a - b))

  // /clear: a new transcript, and nothing of the old conversation.
  await $.classic.SessionStart({ source: 'clear', transcript_path: '/t/two.jsonl' })
  expect(last()).toMatchObject({ transcriptPath: '/t/two.jsonl', state: 'idle', prompt: '', blocks: [] })
})

test('a subagent turn changes nothing', async ($, on) => {
  const { writes, last } = world(on)
  await $.classic.SessionStart({ source: 'startup', transcript_path: '/t/one.jsonl' })
  const before = writes.length

  await $.turn.start({ text: 'sub', turnId: 's1', agentId: 'a1' })
  for await (const _ of $.turn.step({ ...step, turnId: 's1', agentId: 'a1' })) void _
  await $.turn.complete({ ...done, turnId: 's1', agentId: 'a1' })

  expect(writes.length).toBe(before)
  expect(last()).toMatchObject({ state: 'idle', turnId: '', blocks: [] })
})

test('a permission prompt shows as "permission" until the call it is about runs', async ($, on) => {
  // The engine starts a tool call when its block is complete: the prompt comes up
  // before the response's last chunk.
  const { last } = world(on, undefined, async () => {
    await $.tool.check({ tool: 'Bash', input: { command: 'rm x' }, tool_use_id: 'toolu_1' })
    await $.classic.PermissionRequest({ tool_name: 'Bash', tool_input: { command: 'rm x' } })
  })
  await $.classic.SessionStart({ source: 'startup', transcript_path: '/t/one.jsonl' })
  await $.turn.start({ text: 'clean up', turnId: 't1' })
  for await (const _ of $.turn.step({ ...step, turnId: 't1' })) void _
  expect(last()).toMatchObject({ state: 'permission', blocks: [{ index: 1, text: 'Hello there.' }] })

  // Another call of the same response runs without asking: the prompt is still up.
  await $.tool.run({ tool: 'Read', file_path: '/x', tool_use_id: 'toolu_2' })
  expect(last()).toMatchObject({ state: 'permission' })

  await $.tool.run({ tool: 'Bash', command: 'rm x', tool_use_id: 'toolu_1' })
  expect(last()).toMatchObject({ state: 'running' })
})

test('a prompt for a call tool.check did not name ends with the next call that runs', async ($, on) => {
  const { last } = world(on)
  await $.classic.SessionStart({ source: 'startup', transcript_path: '/t/one.jsonl' })
  await $.classic.PermissionRequest({ tool_name: 'Bash', tool_input: { command: 'ls' } })
  expect(last()).toMatchObject({ state: 'permission' })
  await $.tool.run({ tool: 'Bash', command: 'ls', tool_use_id: 'toolu_9' })
  expect(last()).toMatchObject({ state: 'running' })
})

test('the tool the main conversation is running, for as long as it runs', async ($, on) => {
  const { last, runTools } = world(on)
  // Calls that take their time: `reached` says one has got past the mod's hook.
  const finish: Record<string, () => void> = {}
  let reached = () => {}
  const reach = () => new Promise<void>(yes => (reached = yes))
  runTools(
    tool =>
      new Promise(done => {
        finish[tool] = () => done({ result: 'ok' })
        reached()
      }),
  )
  await $.classic.SessionStart({ source: 'startup', transcript_path: '/t/one.jsonl' })
  await $.turn.start({ text: 'look around', turnId: 't1' })
  expect(last()).toMatchObject({ state: 'running', tool: '' })

  let running = reach()
  const bash = $.tool.run({ tool: 'Bash', command: 'ls', tool_use_id: 'toolu_1' })
  await running
  expect(last()).toMatchObject({ state: 'running', tool: 'Bash' })
  // Of two at once it is the later one; a subagent's call is not the conversation's.
  running = reach()
  const read = $.tool.run({ tool: 'Read', file_path: '/x', tool_use_id: 'toolu_2' })
  await running
  expect(last()).toMatchObject({ tool: 'Read' })
  running = reach()
  const inner = $.tool.run({ tool: 'Grep', pattern: 'x', tool_use_id: 'toolu_3', agentId: 'a1' })
  await running
  expect(last()).toMatchObject({ tool: 'Read' })
  finish.Grep!()
  await inner
  finish.Read!()
  await read
  expect(last()).toMatchObject({ tool: 'Bash' })
  finish.Bash!()
  await bash
  expect(last()).toMatchObject({ state: 'running', tool: '' })

  // A call the turn's end overtakes (an interrupt) doesn't stay.
  running = reach()
  void $.tool.run({ tool: 'Bash', command: 'sleep 9', tool_use_id: 'toolu_4' })
  await running
  expect(last()).toMatchObject({ tool: 'Bash' })
  await $.turn.complete({ ...done, turnId: 't1' })
  expect(last()).toMatchObject({ state: 'idle', tool: '' })
})

test('the agents at work are counted, and listed in the rows over the prompt box', async ($, on) => {
  const { last } = world(on)
  mock.clock(on)
  let agents: AgentInfo[] = []
  on('agent.list', () => ({ value: agents }))
  on('agent.spawn', () => ({ agentId: 'a1', model: 'test' }))
  // (The engine's own row for an agent says whether it was asked to leave it out.)
  on('ui.render', ($, e) =>
    $.ui.resolve(e).Text({ children: e.component === 'AgentRow' ? `hidden: ${String(e.props.isHidden)}` : 'engine' }),
  )
  await $.classic.SessionStart({ source: 'startup', transcript_path: '/t/one.jsonl' })
  expect(last()).toMatchObject({ agents: 0, shells: 0 })
  expect(JSON.stringify(await $.ui.render(underlay(10)))).not.toContain('⏺')

  // A foreground agent: the turn draws nothing where the list is.
  agents = [agent('a1', { name: 'scout', label: 'Reading the parser\nline two' }), agent('a2', { status: 'completed' })]
  await $.agent.spawn({ ...spawn, background: false })
  expect(last()).toMatchObject({ agents: 1 })
  const one = JSON.stringify(await $.ui.render(underlay(10)))
  expect(one).toContain('⏺ scout')
  expect(one).toMatch(/Reading the parser · running · \d+s/)
  expect(one).not.toContain('line two')
  expect(one).not.toContain('task a2')

  // More than the terminal's rows less the six at its foot: the last row says so.
  agents = ['a1', 'a2', 'a3', 'a4', 'a5', 'a6'].map(id => agent(id, { status: 'waiting' }))
  await $.turn.complete({ ...done, turnId: 's1', agentId: 'a1' })
  expect(last()).toMatchObject({ agents: 6 })
  const cut = JSON.stringify(await $.ui.render(underlay(10)))
  expect(cut).toContain('task a3 · waiting')
  expect(cut).not.toContain('task a4')
  expect(cut).toContain('+3 more')
  // In a terminal Neovim made higher for them, all have a row.
  const whole = JSON.stringify(await $.ui.render(underlay(12)))
  expect(whole).toContain('task a6')
  expect(whole).not.toContain('more')
  // Not over an agent's own transcript.
  const viewed = { ...underlay(12), props: { ...underlay(12).props, view: { agentId: 'a1' } } }
  expect(JSON.stringify(await $.ui.render(viewed))).not.toContain('task')

  // Claude Code's own row for an agent is left out in the fullscreen layout: the
  // list has it. In the classic one the row is Claude Code's to draw.
  const row = { surface: 'terminal', component: 'AgentRow', requestId: 'a1' } as const
  const props = { ...agent('a1'), rowIds: ['a1'], isHidden: false }
  expect(await $.ui.render({ ...row, viewport: fullscreen, props })).toMatchObject({ children: ['hidden: true'] })
  expect(await $.ui.render({ ...row, viewport: classic, props })).toMatchObject({ children: ['hidden: false'] })

  // The last one ends.
  agents = [agent('a1', { status: 'completed' })]
  await $.turn.complete({ ...done, turnId: 's2', agentId: 'a1' })
  expect(last()).toMatchObject({ agents: 0 })
  expect(JSON.stringify(await $.ui.render(underlay(10)))).not.toContain('⏺')
})

test('the list waits while Claude Code draws the agents it sends to the background', async ($, on) => {
  const { last } = world(on)
  mock.clock(on)
  on('agent.list', () => ({ value: [agent('a1'), agent('a2')] }))
  on('agent.spawn', () => ({ agentId: 'a1', model: 'test' }))
  on('ui.render', ($, e) => $.ui.resolve(e).Text({ children: 'engine' }))
  await $.classic.SessionStart({ source: 'startup', transcript_path: '/t/one.jsonl' })
  await $.turn.start({ text: 'send two agents', turnId: 't1' })

  // The request that launches them: its own text comes before the launch.
  for await (const _ of $.turn.step({ ...step, turnId: 't1' })) void _
  await $.agent.spawn(spawn)
  expect(last()).toMatchObject({ agents: 2 })
  expect(JSON.stringify(await $.ui.render(underlay(10)))).not.toContain('⏺')
  // The reply to the launch has pushed Claude Code's rows out.
  for await (const _ of $.turn.step({ ...step, index: 1, turnId: 't1' })) void _
  expect(JSON.stringify(await $.ui.render(underlay(10)))).toContain('⏺ general-purpose')

  // An agent of an agent draws nothing there; a turn that ends without a word lets go.
  await $.agent.spawn({ ...spawn, parentAgentId: 'a1' })
  expect(JSON.stringify(await $.ui.render(underlay(10)))).toContain('⏺ general-purpose')
  await $.agent.spawn(spawn)
  expect(JSON.stringify(await $.ui.render(underlay(10)))).not.toContain('⏺')
  await $.turn.complete({ ...done, turnId: 't1' })
  expect(JSON.stringify(await $.ui.render(underlay(10)))).toContain('⏺ general-purpose')
})

test("the footer's shells, and its pills as a panel", async ($, on) => {
  const { last } = world(on)
  on('ui.render', ($, e) => $.ui.resolve(e).Text({ children: 'engine' }))
  await $.classic.SessionStart({ source: 'startup', transcript_path: '/t/one.jsonl' })
  const footer = (hint: string) =>
    $.ui.render({
      surface: 'terminal',
      component: 'PromptHint',
      requestId: 'h',
      props: { isDraft: false, isWorking: false, hint },
    })

  await footer('2 shells · ← 1 agent · ↓ to manage')
  expect(last()).toMatchObject({ shells: 2, panel: false })
  // Down to the pill: Enter opens the Background view, of which nothing tells.
  await footer('2 shells · enter to view tasks')
  expect(last()).toMatchObject({ shells: 2, panel: true })
  // Between two answers the hint is empty: nothing changed.
  const writes = last().seq
  await footer('')
  expect(last().seq).toBe(writes)
  // Back at the prompt.
  await footer('1 shell · ← 1 agent · ↓ to manage')
  expect(last()).toMatchObject({ shells: 1, panel: false })
  await footer('? for shortcuts')
  expect(last()).toMatchObject({ shells: 0, panel: false })
})

test('compaction shows while it runs, then the state from before', async ($, on) => {
  const { last } = world(on)
  on('classic.PreCompact', () => ({}))
  on('classic.PostCompact', () => ({}))
  await $.classic.SessionStart({ source: 'startup', transcript_path: '/t/one.jsonl' })

  await $.classic.PreCompact({ trigger: 'manual', custom_instructions: null })
  expect(last()).toMatchObject({ state: 'running' })
  await $.classic.PostCompact({ trigger: 'manual', compact_summary: 'summary' })
  expect(last()).toMatchObject({ state: 'idle' })
})

test('without CLAUDE_READER_LIVE nothing is written', async ($, on) => {
  const { writes } = world(on, {})
  await $.classic.SessionStart({ source: 'startup', transcript_path: '/t/one.jsonl' })
  await $.turn.start({ text: 'say hi', turnId: 't1' })
  expect(writes.length).toBe(0)
})

test('text streams to the file, and reaches the terminal when its block is over', async ($, on) => {
  const order: string[] = []
  const { last } = world(on, undefined, undefined, [
    { kind: 'text', index: 0, text: 'One, ' },
    { kind: 'text', index: 0, text: 'two.' },
    () => order.push('model: the block ends'),
    { kind: 'thinking', index: 1, text: 'hm' },
    { kind: 'text', index: 2, text: 'Three.' },
    () => order.push('model: stops'),
    { kind: 'stop', stopReason: 'end_turn', usage: null },
  ])
  await $.classic.SessionStart({ source: 'startup', transcript_path: '/t/one.jsonl' })
  for await (const chunk of $.turn.step({ ...step, turnId: 't1' })) {
    // (The file has the whole text before the terminal gets the last of it.)
    if (chunk.kind === 'text' && chunk.index === 2) order.push(`file: ${last().blocks.map((b: any) => b.text).join('')}`)
    order.push(`terminal: ${chunk.kind === 'text' ? chunk.text : chunk.kind}`)
  }
  expect(order).toEqual([
    'model: the block ends',
    'terminal: One, ',
    'terminal: two.',
    'terminal: thinking',
    'model: stops',
    'file: One, two.Three.',
    'terminal: Three.',
    'terminal: stop',
  ])
})

test('a response cut short still hands on the text it got to', async ($, on) => {
  world(on, undefined, undefined, [
    { kind: 'text', index: 0, text: 'Partial' },
    () => {
      throw new Error('aborted')
    },
  ])
  await $.classic.SessionStart({ source: 'startup', transcript_path: '/t/one.jsonl' })
  const seen: string[] = []
  let error = ''
  try {
    for await (const chunk of $.turn.step({ ...step, turnId: 't1' })) seen.push(chunk.kind === 'text' ? chunk.text : chunk.kind)
  } catch (e) {
    error = String(e)
  }
  expect(seen).toEqual(['Partial'])
  expect(error).not.toBe('')
})

test('an interrupted turn that completes after the next one started does not end it', async ($, on) => {
  // An interrupt with a prompt queued: the queued prompt's turn starts first.
  const { last } = world(on)
  await $.classic.SessionStart({ source: 'startup', transcript_path: '/t/one.jsonl' })
  await $.turn.start({ text: 'first', turnId: 't1' })
  await $.turn.start({ text: 'queued', turnId: 't2' })
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: true, reason: 'aborted', turnId: 't1' })
  expect(last()).toMatchObject({ state: 'running', turnId: 't2', prompt: 'queued' })
  await $.turn.complete({ ...done, turnId: 't2' })
  expect(last()).toMatchObject({ state: 'idle' })
})

test('a prompt that is one pasted text goes on as it was written', async ($, on) => {
  world(on)
  const submitted: string[] = []
  on('prompt.submit', (_$, e) => {
    submitted.push(e.text)
    return { text: e.text }
  })
  const wrapped = '\n\n<pasted_content id="9b4c">\nFix the test.\n\nThen run it.\n</pasted_content id="9b4c">\n'
  await $.prompt.submit({ text: wrapped, wait: false, origin: { kind: 'composer' } })
  // Typed text around a pasted one is left as Claude Code sends it.
  await $.prompt.submit({ text: `see this:${wrapped}`, wait: false, origin: { kind: 'composer' } })
  await $.prompt.submit({ text: 'plain', wait: false, origin: { kind: 'composer' } })
  expect(submitted).toEqual(['Fix the test.\n\nThen run it.', `see this:${wrapped}`, 'plain'])
})

test('whether the prompt box holds text', async ($, on) => {
  const { last } = world(on)
  on('ui.render', ($, e) => $.ui.resolve(e).Text({ children: 'engine' }))
  on('prompt.change', (_$, e) => ({ text: e.text }))
  await $.classic.SessionStart({ source: 'startup', transcript_path: '/t/one.jsonl' })
  expect(last()).toMatchObject({ box: false })

  const hint = { isDraft: true, isWorking: false, hint: '? for shortcuts' }
  await $.ui.render({ surface: 'terminal', component: 'PromptHint', requestId: 'h', props: hint })
  expect(last()).toMatchObject({ box: true })
  const empty = { ...hint, isDraft: false }
  await $.ui.render({ surface: 'terminal', component: 'PromptHint', requestId: 'h', props: empty })
  expect(last()).toMatchObject({ box: false })
  // A change that isn't typed: a recalled prompt, then a submit.
  await change($, 'again', 'history')
  expect(last()).toMatchObject({ box: true })
  await change($, '', 'clear')
  expect(last()).toMatchObject({ box: false })
})

test('the transcript rows are drawn as nothing in the terminal, and only there', async ($, on) => {
  world(on)
  on('ui.render', ($, e) => $.ui.resolve(e).Text({ children: 'engine' }))
  const reply = { component: 'AssistantMessage', requestId: 'm1', props: { text: 'Hello.', isFirstOfReply: true } } as const
  const prompt = {
    component: 'UserMessage',
    requestId: 'm0',
    props: { text: 'hi', origin: { kind: 'composer' }, isExpanded: false },
  } as const

  const hidden = await $.ui.render({ ...reply, surface: 'terminal', viewport: fullscreen })
  expect(hidden).toMatchObject({ type: 'Box' })
  expect(JSON.stringify(hidden)).not.toContain('Hello')
  // A prompt takes rows: it pushes what can't be hidden out of the terminal.
  expect(await $.ui.render({ ...prompt, surface: 'terminal', viewport: fullscreen })).toMatchObject({
    type: 'Box',
    props: { height: 200 },
  })
  expect(await $.ui.render({ ...reply, surface: 'desktop' })).toMatchObject({ type: 'Text' })
  // In the classic layout each is one row with the mark Neovim looks for, and so are
  // the logo and what a slash command printed. Fullscreen, those two are nothing.
  const mark = { type: 'Text', children: ['\u2800'] }
  expect(await $.ui.render({ ...reply, surface: 'terminal', viewport: classic })).toMatchObject(mark)
  expect(await $.ui.render({ ...prompt, surface: 'terminal', viewport: classic })).toMatchObject(mark)
  const printed = { command: 'cost', args: '', text: 'Done.', isErrored: false }
  const output = { surface: 'terminal', component: 'CommandOutput', requestId: 'c1', props: printed } as const
  expect(await $.ui.render({ ...output, viewport: classic })).toMatchObject(mark)
  expect(await $.ui.render({ ...output, viewport: fullscreen })).toMatchObject({ type: 'Box' })
  // A turn's duration is nothing in either.
  const baked = { word: 'Baked', durationMs: 3000 }
  const took = { surface: 'terminal', component: 'TurnDuration', requestId: 'd1', props: baked } as const
  expect(JSON.stringify(await $.ui.render({ ...took, viewport: classic }))).not.toContain('\u2800')
  // The spinner is not a transcript row. In the classic layout its row starts with the
  // no-break space Neovim shows the prompt from; fullscreen it is as drawn.
  const spinner = { word: 'Baking', message: null, suffix: '…', mode: 'responding' } as const
  const spin = { surface: 'terminal', component: 'Spinner', requestId: 's', props: spinner } as const
  const marked = await $.ui.render({ ...spin, viewport: classic })
  expect(marked).toMatchObject({ type: 'Box', children: [{ type: 'Text', children: ['\u00a0'] }, { type: 'Text' }] })
  expect(JSON.stringify(marked)).not.toContain('\u2800')
  expect(await $.ui.render({ ...spin, viewport: fullscreen })).toMatchObject({ type: 'Text' })
})

test('a command still running after a moment has a panel open', async ($, on) => {
  const { last } = world(on)
  const clock = mock.clock(on)
  let close = () => {}
  on('command.run', (_$, e) =>
    e.command === 'config' ? new Promise(done => (close = () => done({}))) : { text: 'printed' },
  )
  const typed = { args: '', origin: { kind: 'composer' }, presentation: { isFullscreen: true, columns: 120 } } as const
  await $.classic.SessionStart({ source: 'startup', transcript_path: '/t/one.jsonl' })

  // One that prints is over at once.
  await $.command.run({ ...typed, command: 'cost' })
  await clock.advance(1000)
  expect(last()).toMatchObject({ panel: false })

  const run = $.command.run({ ...typed, command: 'config' })
  await clock.advance(100)
  expect(last()).toMatchObject({ panel: false })
  await clock.advance(100)
  expect(last()).toMatchObject({ panel: true, state: 'idle' })
  close()
  await run
  expect(last()).toMatchObject({ panel: false })
})

test('/rewind: its menu is a panel, then the cut; the prompt it put back stays in the box', async ($, on) => {
  const { last } = world(on)
  const clock = mock.clock(on)
  // The menu holds the keys until the person has chosen; then the box has the prompt.
  let menu = false
  let box = ''
  let leaf = 'row-3'
  on('command.run', () => {
    menu = true
    return {}
  })
  on('prompt.fill', () => ({ isFilled: !menu }))
  on('prompt.read', () => ({ value: { text: box, cursor: box.length } }))
  on('prompt.change', (_$, e) => ({ text: e.text }))
  on('session.messages', () => ({ value: [{ role: 'assistant' as const, text: 'ONE', toolUses: [], uuid: leaf }] }))
  const typed = { args: '', origin: { kind: 'composer' }, presentation: { isFullscreen: true, columns: 120 } } as const
  await $.classic.SessionStart({ source: 'startup', transcript_path: '/t/one.jsonl' })
  await $.turn.start({ text: 'say two', turnId: 't2' })
  await $.turn.complete({ ...done, turnId: 't2' })

  await $.command.run({ ...typed, command: 'rewind' }) // returns as the menu opens
  await clock.advance(10)
  expect(last()).toMatchObject({ panel: true, rewound: null })
  await clock.advance(1000)
  expect(last()).toMatchObject({ panel: true })

  leaf = 'row-1'
  menu = false
  box = 'say two'
  await change($, box, 'engine')
  await clock.advance(200)
  expect(last()).toMatchObject({ panel: false, box: true, prompt: '', rewound: { leaf: 'row-1' } })
  expect(box).toBe('say two')
  expect(last().rewound.at).toMatch(/^\d{4}-\d\d-\d\dT/)
})

test('/rewind left without a choice reports nothing', async ($, on) => {
  const { last } = world(on)
  const clock = mock.clock(on)
  let menu = false
  on('command.run', () => {
    menu = true
    return {}
  })
  on('prompt.fill', () => ({ isFilled: !menu }))
  on('prompt.read', () => ({ value: { text: '', cursor: 0 } }))
  on('session.messages', () => ({ value: [{ role: 'assistant' as const, text: 'ONE', toolUses: [], uuid: 'row-1' }] }))
  const typed = { args: '', origin: { kind: 'composer' }, presentation: { isFullscreen: true, columns: 120 } } as const
  await $.classic.SessionStart({ source: 'startup', transcript_path: '/t/one.jsonl' })
  await $.command.run({ ...typed, command: 'rewind' })
  await clock.advance(300)
  expect(last()).toMatchObject({ panel: true })
  menu = false
  await clock.advance(300)
  expect(last()).toMatchObject({ panel: false, rewound: null })
})

test('fills that were refused before the command ran are not its dialog', async ($, on) => {
  const { last } = world(on)
  const clock = mock.clock(on)
  on('command.run', () => ({ text: 'printed' }))
  on('prompt.fill', () => ({ isFilled: false })) // another plugin keeps the box to itself
  const typed = { args: '', origin: { kind: 'composer' }, presentation: { isFullscreen: true, columns: 120 } } as const
  await $.classic.SessionStart({ source: 'startup', transcript_path: '/t/one.jsonl' })
  await $.command.run({ ...typed, command: 'cost' })
  await clock.advance(1000)
  expect(last()).toMatchObject({ panel: false, rewound: null })
})

test('a command that leaves no dialog reports no rewind', async ($, on) => {
  const { writes, last } = world(on)
  const clock = mock.clock(on)
  on('command.run', () => ({ text: 'printed' }))
  on('prompt.fill', () => ({ isFilled: true }))
  const typed = { args: '', origin: { kind: 'composer' }, presentation: { isFullscreen: true, columns: 120 } } as const
  await $.classic.SessionStart({ source: 'startup', transcript_path: '/t/one.jsonl' })
  const before = writes.length
  await $.command.run({ ...typed, command: 'cost' })
  await clock.advance(1000)
  expect(writes.length).toBe(before)
  expect(last()).toMatchObject({ panel: false, rewound: null })
})

test('outside Neovim nothing is hidden or held back', async ($, on) => {
  world(on, {})
  on('ui.render', ($, e) => $.ui.resolve(e).Text({ children: 'engine' }))
  on('ui.tip', () => ({ id: 'a-tip', text: 'Read the runbook first' }))
  expect(
    await $.ui.render({
      surface: 'terminal',
      component: 'AssistantMessage',
      requestId: 'm1',
      props: { text: 'Hello.', isFirstOfReply: true },
    }),
  ).toMatchObject({ type: 'Text' })
  expect(await $.ui.tip({ candidates: [] })).toMatchObject({ id: 'a-tip' })
})

test('no tips under the spinner', async ($, on) => {
  world(on)
  on('ui.tip', () => ({ id: 'a-tip', text: 'Read the runbook first' }))
  expect(await $.ui.tip({ candidates: [] })).toEqual({ id: null })
})
