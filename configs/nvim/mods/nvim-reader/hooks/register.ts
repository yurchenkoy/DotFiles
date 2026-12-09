import { atom, read, update } from 'claude-code'
import type { AgentInfo, EngineInterface, Register, TurnStepChunk } from 'claude-code'

import type { AgentLine } from '../types/index'

// The Claude Code half of Neovim's claude_reader (lua/claude_reader/ in this config).
// Neovim starts `claude --plugin-dir <this folder>` with CLAUDE_READER_LIVE naming a
// file. There the conversation is read in a Neovim buffer, and the terminal is a small
// window under it: Claude Code's prompt, with room for little else. So this mod does
// four things:
//
// 1. It keeps that file up to date with what the transcript can't tell Neovim:
//   - which transcript the terminal is on (it changes on /clear, /resume and a fork),
//   - the turn's state (idle / running / permission), and whether a dialog holds the
//     keys after a slash command: Neovim gives the terminal the room for it while
//     Claude waits for the person,
//   - the tool Claude is running, and how many agents and background shells it
//     has at work, for Neovim's statusline,
//   - the text of the reply while it streams. The transcript only gets a text block
//     once the block is complete, so a long answer would show up all at once,
//   - where the conversation ends after a rewind, which the transcript doesn't record.
//   The file is rewritten whole ($.fs has no append), at most every WRITE_MS while
//   text streams. Its shape is `Live` below; lua/claude_reader/session.lua reads it.
//
// 2. It keeps the conversation out of the terminal: its rows are drawn as nothing
//    (`ui.render`), and a reply's text is held back while it streams (`turn.step`).
//    That leaves the spinner, the prompt, the dialogs and the panels.
//
// 3. It passes on a prompt as it was written. Neovim pastes the prompts written in
//    its draft buffer into the terminal, and Claude Code sends a long paste wrapped
//    in <pasted_content> tags.
//
// 4. It tells Neovim where the prompt starts, or lists the agents, by the layout
//    Claude Code draws in. Neovim starts it in the classic one, on the terminal's
//    main screen: the conversation is printed and the prompt drawn after it, as
//    many rows as it has. There every prompt and reply is one row holding MARK, and
//    Neovim makes the terminal's window as high as what follows the last of those
//    (`gauge` in lua/claude_reader/window.lua). Claude Code's own list of agents is
//    under the prompt box there. In the fullscreen layout (the person's own
//    `--settings` can ask for it) the terminal has a fixed number of rows, the upper
//    ones for the conversation: that is pushed out of them by empty rows, and the
//    mod lists the agents at work there, since Claude Code's own list only shows
//    where the terminal is high.
//
// Without CLAUDE_READER_LIVE (a `claude` started any other way) it does nothing.

type Live = {
  v: 1
  /** Higher in every write, so the reader can tell a newer state from an older one. */
  seq: number
  transcriptPath: string
  state: 'idle' | 'running' | 'permission'
  /** A slash command has a panel or a dialog open (/config, /resume, /rewind), or
   *  the person is at the footer's "↓ to manage" (the Background view). */
  panel: boolean
  /** Claude Code's own prompt box holds text. */
  box: boolean
  /** The tool the main conversation is running, as the model names it ('' when none;
   *  of several at once, the one started last). */
  tool: string
  /** The agents at work or waiting (subagents, teammates): the rows the list over
   *  the prompt box has, where the terminal has the room for them (see FOOT_ROWS). */
  agents: number
  /** Background shells, as the footer under the prompt box counts them. */
  shells: number
  turnId: string
  /** The prompt the latest turn started with. A new session's transcript isn't
   *  written before its first reply is complete, so the reader has no other source. */
  prompt: string
  /** The model request within the turn; `blocks` are that one request's. */
  step: number
  /** When that request was made, in ms since the epoch: the transcript rows of its
   *  blocks are stamped later than this, which is how the reader pairs them up. */
  startedAt: number
  /** The text blocks of the latest response, each whole so far. */
  blocks: { index: number; text: string }[]
  /** The conversation was cut back (a rewind, or an interrupt before the reply began):
   *  the uuid of its last row now (null when none is left), and when that was read,
   *  as the transcript stamps its rows. */
  rewound: { at: string; leaf: string | null } | null
}

const WRITE_MS = 120
// A command still running after this long has a panel open (one that only prints is
// over before that); and how often a dialog a command left behind is looked at.
const PANEL_MS = 150

// A prompt (or the echo of a slash command, or a reply's text) is drawn as this many
// empty rows, more than the terminal has: it pushes the rows that can't be hidden
// out of sight, so the terminal only shows the ones since the last of them.
const PROMPT_ROWS = 200
// In the classic layout those rows would be printed, every one, each time Claude
// Code draws its screen anew. There a prompt or a reply is one row that looks empty
// and isn't (a braille pattern with no dots): Neovim shows the terminal from the row
// after the last of them (MARK in lua/claude_reader/window.lua).
const MARK = '\u2800'
// The spinner's row starts with this (a no-break space, drawn as a space): Neovim
// shows the prompt from there while Claude works, and from the box's top edge while
// it doesn't. The rows above it, which no component stands for (a slash command's
// echo and "⎿" result, "Interrupted"), are the conversation's to show.
const SPIN = '\u00a0'

// How often the agents are looked at while there are some: their rows say what each
// is doing and for how long.
const AGENTS_MS = 2000
// An agent with one of these is at work or will be again; any other has ended.
const BUSY: readonly string[] = ['pending', 'running', 'waiting', 'idle']
// The rows at the foot of the terminal the list of agents keeps out of: the
// spinner's, the hint's over the prompt box, the box's three and the footer's. In a
// terminal of ten rows that leaves the list four; Neovim gives the terminal a row
// more for each agent past that.
const FOOT_ROWS = 6
// The footer's words while one of its pills is chosen ("2 shells · enter to view
// tasks"), and its count of background shells.
const CHOSEN = /(^|· )enter to /
const SHELLS = /(\d+) shells?\b/

// A prompt that is one pasted text and nothing else, as Claude Code submits it.
const PASTED = /^\s*<pasted_content id="([^"]*)">\n([\s\S]*)\n<\/pasted_content id="\1">\s*$/

const live: Live = {
  v: 1,
  seq: 0,
  transcriptPath: '',
  state: 'idle',
  panel: false,
  box: false,
  tool: '',
  agents: 0,
  shells: 0,
  turnId: '',
  prompt: '',
  step: 0,
  startedAt: 0,
  blocks: [],
  rewound: null,
}
let path: string | undefined | null = null // null: CLAUDE_READER_LIVE not read yet
let commands = 0 // slash commands running
let settling = false // a dialog a command left behind is being followed
let lastWrite = 0
// A compaction runs, and the state it will give way to.
let compacting = false
let beforeCompact: Live['state'] = 'idle'
// What this session was sent, prompts and slash commands: text that comes back into
// the prompt box and is one of them was put there by Claude Code, not typed.
const sent: string[] = []
function remember(text: string): void {
  sent.push(text)
  if (sent.length > 200) sent.shift()
}
// Tool calls by tool_use id: `checked` were ruled "ask", `asked` are in front of the
// person now. With them a parallel call that needs no permission can run without the
// state leaving "permission" while the prompt of another is still up.
let checked: { id: string; tool: string }[] = []
const asked = new Set<string>()
// The main conversation's tool calls that are running, in the order they started.
let running: { tool: string }[] = []
// The list of agents as drawn: kept in the session's state, which draws it again
// when it changes.
const lines = atom({ plugin: 'nvim-reader', key: 'agents' } as const, [] as readonly AgentLine[])
// Claude Code is drawing "2 background agents launched" and a row for each, where
// the list would be: the list waits until the reply's next text has pushed those out.
const isHeld = atom({ plugin: 'nvim-reader', key: 'isHeld' } as const, false)
let isHolding = false
// The timer that looks at the agents, while there are some.
let watch: { cancel: () => void } | undefined
// The person is at one of the footer's pills, or in the view it opens.
let isChoosing = false

// Writes run one after another: the streaming write isn't awaited, and without the
// queue it could finish after a later one and leave an older snapshot in the file.
let queue: Promise<void> = Promise.resolve()

// Write the file as `live` stands now. Hooks await this, so what a hook sets is on
// disk before the engine goes on and the writes land in the order of the events.
function write($: EngineInterface): Promise<void> {
  queue = queue.then(() => writeNow($))
  return queue
}

// The file to write, or undefined when Neovim didn't start this `claude`.
async function livePath($: EngineInterface): Promise<string | undefined> {
  if (path === null) path = (await $.env.get('CLAUDE_READER_LIVE')) || undefined
  return path
}

async function writeNow($: EngineInterface): Promise<void> {
  try {
    const path = await livePath($)
    if (path === undefined) return
    // A timestamp rather than a counter, so it keeps rising when the mod is reloaded.
    live.seq = Math.max(live.seq + 1, Date.now())
    lastWrite = Date.now()
    await $.fs.write(path, JSON.stringify({ ...live, panel: live.panel || isChoosing }))
  } catch {
    // The reader misses one update; the next write carries everything again.
  }
}

function set($: EngineInterface, state: Live['state']): Promise<void> {
  live.state = state
  compacting = false
  return write($)
}

// Whether Claude Code's prompt box holds text: Neovim doesn't paste a prompt onto it.
// Two events say so, neither always: the hint under the box is drawn again when that
// changes, but not while a panel covers it; a change of the box that isn't the
// person's typing (a submit empties it, a rewind fills it) is an event of its own.
function setBox($: EngineInterface, box: boolean): void {
  if (box !== live.box) {
    live.box = box
    void write($)
  }
}

// A tool call has started or ended: the file names the one running now.
function setTool($: EngineInterface): Promise<void> {
  const tool = running[running.length - 1]?.tool ?? ''
  if (tool === live.tool) return Promise.resolve()
  live.tool = tool
  return write($)
}

function hold($: EngineInterface, held: boolean): void {
  if (held === isHolding) return
  isHolding = held
  void update($, isHeld, () => held).catch(() => {})
}

// "12s", "3m", "1h 20m": how long an agent has been at it.
function since(started: number, now: number): string {
  const seconds = Math.max(0, Math.round((now - started) / 1000))
  if (seconds < 60) return `${seconds}s`
  const minutes = Math.floor(seconds / 60)
  return minutes < 60 ? `${minutes}m` : `${Math.floor(minutes / 60)}h ${minutes % 60}m`
}

function line(agent: AgentInfo, now: number): AgentLine {
  // (The label is a model's text, line breaks and all.)
  const doing = (agent.label.split('\n')[0] ?? '').trim()
  const what = [doing, agent.status, since(agent.startTime, now)].filter(part => part !== '').join(' · ')
  return { id: agent.id, name: agent.name ?? agent.type, what }
}

// The agents may have changed: one started, ended, or went on to something else.
// Their list is drawn again if it reads differently, and the file told their number.
// Nothing says when an agent ends, so while there are some they are looked at every
// AGENTS_MS.
async function lookAtAgents($: EngineInterface): Promise<void> {
  try {
    if ((await livePath($)) === undefined) return
    const busy = (await $.agent.list()).filter(agent => BUSY.includes(agent.status))
    busy.sort((a, b) => a.startTime - b.startTime)
    if (busy.length > 0) watch ??= $.clock.every(AGENTS_MS, () => void lookAtAgents($))
    else watch = void watch?.cancel()
    const now = Date.now()
    const next = busy.map(agent => line(agent, now))
    if (JSON.stringify(next) !== JSON.stringify(await read($, lines))) await update($, lines, () => next)
    if (busy.length !== live.agents) {
      live.agents = busy.length
      await write($)
    }
  } catch {
    // The list keeps what it had; the next look puts it right.
  }
}

// The uuid of the conversation's last row, null when it has none; undefined when
// it can't be read.
async function lastRow($: EngineInterface): Promise<string | null | undefined> {
  const rows = await $.session.messages({ last: 1 })
  return Array.isArray(rows) ? (rows[0]?.uuid ?? null) : undefined
}

// Claude Code may have cut the conversation back, which no transcript row says: the
// reader is told the conversation's last row. `before` is that row as it was before
// the dialog that may have cut: with the same row after it, nothing was (the person
// left /rewind's menu). `restored` is the prompt Claude Code put back into its box
// on the occasion, which stays there for the person.
// (One at a time: a rewind raises it twice, as its menu closes and as the prompt
// lands in the box.)
let syncing: Promise<void> = Promise.resolve()
function resync($: EngineInterface, before?: { leaf: string | null | undefined }, restored?: string): Promise<void> {
  syncing = syncing.then(() => resyncNow($, before, restored))
  return syncing
}

async function resyncNow(
  $: EngineInterface,
  before?: { leaf: string | null | undefined },
  restored?: string,
): Promise<void> {
  try {
    if ((await livePath($)) === undefined) return
    const leaf = await lastRow($)
    if (leaf === undefined || (before !== undefined && leaf === before.leaf)) return
    live.rewound = { at: new Date().toISOString(), leaf }
    // The latest turn's prompt and reply may be what was cut: the reader shows them
    // from here only while the transcript doesn't have them.
    restored ??= (await $.prompt.read()).text
    if (leaf === null || live.prompt === restored) live.prompt = ''
    live.blocks = []
    await write($)
  } catch {
    // Neovim keeps what it had: the reader catches up with the next prompt.
  }
}

// Does a dialog hold the keys? An empty fill changes nothing in the box, and is
// refused while one does. (A refusal without a cause is another plugin's, which
// counts the same; `no_composer` is a session with no box at all.)
async function hasDialog($: EngineInterface): Promise<boolean> {
  try {
    const probe = await $.prompt.fill({ text: '', mode: 'insert' })
    return !probe.isFilled && probe.refusal !== 'no_composer'
  } catch {
    return false
  }
}

// A slash command has returned. Most are done with that, but /rewind returns as its
// menu opens: `panel` stays true until no dialog holds the keys.
async function settle($: EngineInterface): Promise<void> {
  if (settling) return
  settling = true
  try {
    let before: { leaf: string | null | undefined } | undefined
    while (commands === 0 && (await hasDialog($))) {
      before ??= { leaf: await lastRow($).catch(() => undefined) }
      if (!live.panel) {
        live.panel = true
        await write($)
      }
      await new Promise<void>(done => $.clock.after(PANEL_MS, done))
    }
    if (commands > 0) return // another command took over
    if (live.panel) {
      live.panel = false
      await write($)
    }
    if (before !== undefined) await resync($, before)
  } finally {
    settling = false
  }
}

// Is this drawn on the terminal's main screen (Claude Code's classic layout), and not
// in its fullscreen one? Neovim starts `claude` in the classic layout; a person's
// own --settings can still ask for the other.
function isClassic(e: { viewport?: { isFullscreen?: boolean } }): boolean {
  return e.viewport?.isFullscreen !== true
}

// None of these hooks decides anything: each passes its event on (a pasted prompt
// without its wrapping, all else unchanged), and one that fails is skipped by the
// engine, which goes on without it.
export const register: Register = on => {
  // startup, resume, clear, compact and fork all come through here with the
  // transcript the session is on from now.
  on('classic.SessionStart', async ($, e, next) => {
    live.transcriptPath = e.transcript_path
    live.prompt = ''
    live.blocks = []
    live.rewound = null
    running = []
    live.tool = ''
    hold($, false)
    await set($, 'idle')
    return next(e)
  })

  // Only the main conversation is mirrored: a subagent's turns carry an agentId.
  // (Those say an agent is at work: its row in the list.)
  on('turn.start', async ($, e, next) => {
    if (e.agentId !== undefined) void lookAtAgents($)
    if (e.agentId === undefined) {
      live.turnId = e.turnId
      live.prompt = e.text
      live.step = 0
      live.blocks = []
      remember(e.text)
      if (live.transcriptPath === '') live.transcriptPath = (await $.session.info()).transcriptPath
      await set($, 'running')
    }
    return next(e)
  })

  // The reply's text goes to the file as it streams, and to the terminal only once
  // its block is complete: in a window of a few rows the streaming text would scroll
  // by three lines at a time in place of the spinner. (Complete, its row is drawn as
  // nothing, see `ui.render` below.) The chunks themselves all go on, in their order:
  // what is yielded here is also what the transcript records.
  on('turn.step', async function* ($, e, next) {
    if (e.agentId !== undefined || (await livePath($)) === undefined) return yield* next(e)
    live.turnId = e.turnId
    live.step = e.index
    live.startedAt = Date.now()
    live.blocks = []
    // A new request: every call of the one before has been answered.
    checked = []
    asked.clear()
    await set($, 'running')
    let isWriting = false
    // (Text of a request made after the agents were launched: the reply to that.)
    const wasHolding = isHolding
    let hasText = false
    const held: TurnStepChunk[] = []
    const stream = next(e)
    try {
      for await (const chunk of stream) {
        if (chunk.kind === 'text') {
          hasText = true
          let block = live.blocks.find(b => b.index === chunk.index)
          if (block === undefined) live.blocks.push((block = { index: chunk.index, text: '' }))
          block.text += chunk.text
          // The one write that isn't awaited: the reply must not wait for the file.
          // The awaited write at `stop` carries the whole text whatever becomes of it.
          if (!isWriting && Date.now() - lastWrite >= WRITE_MS) {
            isWriting = true
            void write($).finally(() => {
              isWriting = false
            })
          }
          held.push(chunk)
          continue
        }
        if (chunk.kind === 'stop') await write($)
        // Anything else ends the text before it: its block's end, another block.
        yield* held.splice(0)
        yield chunk
      }
    } finally {
      // A response cut short (an interrupt, an error) keeps the text it got to.
      yield* held.splice(0)
      if (wasHolding && hasText) hold($, false)
    }
    return await stream.result
  })

  // `prompt` and `blocks` stay: their transcript rows can be written a moment after
  // the turn ends, and the reader shows them until it has the rows.
  // (Not for a turn that is no longer the latest: after an interrupt with a prompt
  // queued, the queued prompt's turn starts before the interrupted one completes.)
  on('turn.complete', async ($, e, next) => {
    if (e.agentId !== undefined) await lookAtAgents($)
    if (e.agentId === undefined && (e.turnId === live.turnId || live.turnId === '')) {
      checked = []
      asked.clear()
      running = []
      live.tool = ''
      hold($, false)
      await set($, 'idle')
    }
    return next(e)
  })

  // A prompt Neovim pasted that Claude Code took for a pasted text (more than a few
  // lines): it is the person's own writing, so it goes on without the wrapping, to
  // the model and to the transcript.
  on('prompt.submit', async ($, e, next) => {
    const pasted = e.command === undefined && e.isMeta !== true ? PASTED.exec(e.text) : null
    return pasted === null || (await livePath($)) === undefined ? next(e) : next({ ...e, text: pasted[2]! })
  })

  // Text put into the prompt box that is a prompt of this session: Claude Code put
  // it back, having cut the conversation at it (an interrupt before the reply began,
  // a rewind by Esc Esc). The hook itself returns at once: the box is the person's
  // to type in.
  on('prompt.change', ($, e, next) => {
    // (Kinds this doesn't know count as the engine's, as its types ask.)
    const isEngine = !['history', 'clear', 'undo', 'plugin', 'app'].includes(e.origin.kind)
    if (isEngine && e.text !== '' && sent.includes(e.text)) void resync($, undefined, e.text)
    setBox($, e.text !== '')
    return next(e)
  })

  // A permission prompt is about to show (AskUserQuestion's dialog comes this way
  // too). The event doesn't say which call it is about; `tool.check`, which ruled
  // "ask" just before it, does.
  on('tool.check', async ($, e, next) => {
    const verdict = await next(e)
    if (verdict.decision === 'ask' && e.tool_use_id !== undefined) {
      checked.push({ id: e.tool_use_id, tool: String(e.tool) })
    }
    return verdict
  })
  on('classic.PermissionRequest', async ($, e, next) => {
    const i = checked.findIndex(call => call.tool === e.tool_name)
    if (i >= 0) asked.add(checked.splice(i, 1)[0]!.id)
    await set($, 'permission')
    return next(e)
  })
  // Fires once a call is allowed, by the person or without asking. The prompt is
  // gone when the call it was about runs (or, where that call isn't known, any call).
  // The call runs until `next` returns: that long the file names its tool, for the
  // main conversation's calls (a subagent's carry an agentId).
  on('tool.run', async ($, e, next) => {
    checked = checked.filter(call => call.id !== e.tool_use_id)
    if (e.tool_use_id !== undefined) asked.delete(e.tool_use_id)
    if (live.state === 'permission' && asked.size === 0) await set($, 'running')
    if (e.agentId !== undefined) return next(e)
    const call = { tool: String(e.tool) }
    running.push(call)
    await setTool($)
    try {
      return await next(e)
    } finally {
      running = running.filter(other => other !== call)
      await setTool($)
    }
  })

  // /compact runs outside a turn, an automatic compaction in the middle of one.
  on('classic.PreCompact', async ($, e, next) => {
    beforeCompact = live.state
    await set($, 'running')
    compacting = true
    return next(e)
  })
  on('classic.PostCompact', async ($, e, next) => {
    if (compacting) await set($, beforeCompact)
    return next(e)
  })

  // A command with a panel returns when the panel closes; `panel` is true from
  // PANEL_MS after it started until then, and on while a dialog it left behind is
  // up (see settle). (/compact takes long too, with nothing to look at.)
  on('command.run', async ($, e, next) => {
    if (e.command === 'compact' || (await livePath($)) === undefined) return next(e)
    remember(`/${e.command}${e.args === '' ? '' : ` ${e.args}`}`)
    // (If fills are refused before the command has run, that is not a dialog of its
    // making, and nothing to follow afterwards.)
    const isRefusing = commands === 0 && !settling && (await hasDialog($))
    commands += 1
    const timer = $.clock.after(PANEL_MS, () => {
      live.panel = true
      void write($)
    })
    try {
      return await next(e)
    } finally {
      timer.cancel()
      commands -= 1
      if (commands === 0) {
        if (isRefusing) {
          if (live.panel) {
            live.panel = false
            await write($)
          }
        } else {
          void settle($).catch(() => {})
        }
      }
    }
  })

  // The transcript's rows are drawn as nothing in the terminal: the reader has them.
  // What is left there on purpose: the spinner, permission dialogs and questions (the
  // engine's own), panels, and the rows no component stands for (the "Interrupted"
  // notice, `!` commands), which are about what just happened at the prompt.
  on(
    'ui.render',
    {
      surface: 'terminal',
      component: [
        'ToolUse',
        'ToolGroup',
        'ToolResult',
        'ToolProgress',
        'TurnDuration',
        'InfoNotice',
      ],
    },
    async ($, e, next) => ((await livePath($)) === undefined ? next(e) : $.ui.resolve(e).Box({})),
  )
  // (In the classic layout these two are marks: the logo is the first row of every
  // full drawing, and what a slash command printed comes after its echo, which no
  // component stands for.)
  on('ui.render', { surface: 'terminal', component: ['Welcome', 'CommandOutput'] }, async ($, e, next) => {
    if ((await livePath($)) === undefined) return next(e)
    const { Box, Text } = $.ui.resolve(e)
    return isClassic(e) ? Text({ children: MARK }) : Box({})
  })
  // (A reply's text too: it pushes out the rows of its turn that came before it, like
  // "2 background agents launched", which would lie under the list of agents.)
  on('ui.render', { surface: 'terminal', component: ['UserMessage', 'AssistantMessage'] }, async ($, e, next) => {
    if ((await livePath($)) === undefined) return next(e)
    const { Box, Text } = $.ui.resolve(e)
    return isClassic(e) ? Text({ children: MARK }) : Box({ height: PROMPT_ROWS })
  })
  // (In the classic layout: see SPIN.)
  on('ui.render', { surface: 'terminal', component: 'Spinner' }, async ($, e, next) => {
    if ((await livePath($)) === undefined || !isClassic(e)) return next(e)
    const { Box, Text } = $.ui.resolve(e)
    return Box({ flexDirection: 'row', children: [Text({ children: SPIN }), await next(e)] })
  })
  // No "Tip: ..." under the spinner.
  on('ui.tip', async ($, e, next) => ((await livePath($)) === undefined ? next(e) : { id: null }))

  // The line under the prompt box, drawn as it is: it says whether the box holds
  // text, how many background shells run, and whether the person has gone down to
  // one of its pills ("↓ to manage"), from where Enter opens the Background view.
  // Nothing says that the view is open: the footer is drawn again when the person
  // is back at the prompt, and until then the view counts as a panel, which gets
  // the rows it needs. (Between two answers the hint is empty for a moment.)
  on('ui.render', { surface: 'terminal', component: 'PromptHint' }, ($, e, next) => {
    setBox($, e.props.isDraft)
    const hint = e.props.hint
    const shells = Number(SHELLS.exec(hint)?.[1] ?? 0)
    if (hint !== '' && (shells !== live.shells || CHOSEN.test(hint) !== isChoosing)) {
      live.shells = shells
      isChoosing = CHOSEN.test(hint)
      void write($)
    }
    return next(e)
  })

  // The list of agents, from the terminal's first row down. It is drawn under the
  // interface, which shows through only where Claude Code left a cell empty and not
  // at all while a dialog is open; so it is kept to the rows Claude Code leaves
  // empty: all but FOOT_ROWS, the last of them for "+2 more" where the agents are
  // more than that. (Not over an agent's own transcript, opened from the Background
  // view.)
  on('ui.render', { surface: 'terminal', component: 'Underlay' }, async ($, e, next) => {
    if ((await livePath($)) === undefined) return next(e)
    const { Box, Text } = $.ui.resolve(e)
    const isShown = e.props.view.agentId === undefined && !(await read($, isHeld))
    const agents = isShown ? await read($, lines) : []
    const room = Math.max(0, e.props.rows - FOOT_ROWS)
    const shown = agents.length > room ? agents.slice(0, Math.max(0, room - 1)) : agents
    const rows = shown.map(agent =>
      Box({
        children: [
          Text({ wrap: 'truncate-end', children: `⏺ ${agent.name}  ` }),
          Text({ dimColor: true, wrap: 'truncate-end', children: agent.what }),
        ],
      }),
    )
    if (room > 0 && shown.length < agents.length) {
      rows.push(Text({ dimColor: true, children: `  +${agents.length - shown.length} more · ↓ to manage` }))
    }
    // (Down against the spinner's row: next to the prompt box, as Claude Code's own
    // list is under it.)
    return Box({ flexDirection: 'column', justifyContent: 'flex-end', width: e.props.columns, height: room, children: rows })
  })

  // An agent's row in Claude Code's own list, which is under the prompt box where
  // the terminal has the rows for it: left out, the list over the box has it. (The
  // footer's "↓ to manage" and the Background view keep every agent.) The row is
  // asked for when an agent starts and as it goes on, drawn or not.
  on('ui.render', { surface: 'terminal', component: 'AgentRow' }, async ($, e, next) => {
    if ((await livePath($)) === undefined) return next(e)
    void lookAtAgents($)
    return isClassic(e) ? next(e) : next({ ...e, props: { ...e.props, isHidden: true } })
  })
  // (For agents the main conversation sends off to the background, Claude Code
  // draws its rows where the list is: see `isHeld`.)
  on('agent.spawn', async ($, e, next) => {
    if (e.background && e.parentAgentId === undefined && (await livePath($)) !== undefined) hold($, true)
    const spawned = await next(e)
    await lookAtAgents($)
    return spawned
  })
}
