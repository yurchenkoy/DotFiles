import type { EngineInterface, Register, TurnStepChunk } from 'claude-code'

// The Claude Code half of Neovim's claude_reader (lua/claude_reader/ in this config).
// Neovim starts `claude --plugin-dir <this folder>` with CLAUDE_READER_LIVE naming a
// file. There the conversation is read in a Neovim buffer, and the terminal is a small
// window under it: Claude Code's prompt, with room for little else. So this mod does
// three things:
//
// 1. It keeps that file up to date with what the transcript can't tell Neovim:
//   - which transcript the terminal is on (it changes on /clear, /resume and a fork),
//   - the turn's state (idle / running / permission), and whether a dialog holds the
//     keys after a slash command: Neovim gives the terminal more rows while Claude
//     waits for the person,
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
// Without CLAUDE_READER_LIVE (a `claude` started any other way) it does nothing.

type Live = {
  v: 1
  /** Higher in every write, so the reader can tell a newer state from an older one. */
  seq: number
  transcriptPath: string
  state: 'idle' | 'running' | 'permission'
  /** A slash command has a panel or a dialog open (/config, /resume, /rewind). */
  panel: boolean
  /** Claude Code's own prompt box holds text. */
  box: boolean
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

// A prompt (or the echo of a slash command) is drawn as this many empty rows, more
// than the terminal has: it pushes the rows that can't be hidden out of sight, so
// the terminal only shows the ones since the last prompt.
const PROMPT_ROWS = 200

// A prompt that is one pasted text and nothing else, as Claude Code submits it.
const PASTED = /^\s*<pasted_content id="([^"]*)">\n([\s\S]*)\n<\/pasted_content id="\1">\s*$/

const live: Live = {
  v: 1,
  seq: 0,
  transcriptPath: '',
  state: 'idle',
  panel: false,
  box: false,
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
    await $.fs.write(path, JSON.stringify(live))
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
    await set($, 'idle')
    return next(e)
  })

  // Only the main conversation is mirrored: a subagent's turns carry an agentId.
  on('turn.start', async ($, e, next) => {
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
    const held: TurnStepChunk[] = []
    const stream = next(e)
    try {
      for await (const chunk of stream) {
        if (chunk.kind === 'text') {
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
    }
    return await stream.result
  })

  // `prompt` and `blocks` stay: their transcript rows can be written a moment after
  // the turn ends, and the reader shows them until it has the rows.
  // (Not for a turn that is no longer the latest: after an interrupt with a prompt
  // queued, the queued prompt's turn starts before the interrupted one completes.)
  on('turn.complete', async ($, e, next) => {
    if (e.agentId === undefined && (e.turnId === live.turnId || live.turnId === '')) {
      checked = []
      asked.clear()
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
  on('tool.run', async ($, e, next) => {
    checked = checked.filter(call => call.id !== e.tool_use_id)
    if (e.tool_use_id !== undefined) asked.delete(e.tool_use_id)
    if (live.state === 'permission' && asked.size === 0) await set($, 'running')
    return next(e)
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
        'AssistantMessage',
        'ToolUse',
        'ToolGroup',
        'ToolResult',
        'ToolProgress',
        'TurnDuration',
        'CommandOutput',
        'InfoNotice',
        'Welcome',
      ],
    },
    async ($, e, next) => ((await livePath($)) === undefined ? next(e) : $.ui.resolve(e).Box({})),
  )
  on('ui.render', { surface: 'terminal', component: 'UserMessage' }, async ($, e, next) =>
    (await livePath($)) === undefined ? next(e) : $.ui.resolve(e).Box({ height: PROMPT_ROWS }),
  )
  // No "Tip: ..." under the spinner.
  on('ui.tip', async ($, e, next) => ((await livePath($)) === undefined ? next(e) : { id: null }))

  // The line under the prompt box, drawn as it is: it says whether the box holds text.
  on('ui.render', { surface: 'terminal', component: 'PromptHint' }, ($, e, next) => {
    setBox($, e.props.isDraft)
    return next(e)
  })
}
