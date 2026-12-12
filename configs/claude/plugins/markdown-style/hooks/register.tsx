import type { Register, RenderSurface } from 'claude-code'

import { parseBlocks } from './markdown'
import type { Block } from './markdown'
import type { Ctx } from './render'
import { codeBlock, reply } from './render'
import { codeLayout, palette } from './palette'

// Claude's replies drawn as the owner's Neovim draws markdown (render-markdown.nvim
// with the tokyo-dark-plus theme), in the terminal. Other surfaces keep their own
// drawing, and so does anything this mod fails on: a hook that throws falls back
// to Claude Code's.

// The reply's gutter, as Claude Code draws it: its bullet (`⏺` in the theme's text
// colour) on a reply's first block, and the text two columns in.
const GUTTER = 2
// Claude Code's own message rows open with one empty row; a tree drawn in their place
// keeps it (marginTop).

// Parsed replies by their text, so a redraw (a scroll, a resize) does not parse
// again. Small and reset when full: a module variable starts over on a reload.
const parsed = new Map<string, Block[]>()
function parse(text: string): Block[] {
  let found = parsed.get(text)
  if (found === undefined) {
    if (parsed.size > 200) parsed.clear()
    found = parseBlocks(text)
    parsed.set(text, found)
  }
  return found
}

const lines = (source: string) => {
  const n = source.split('\n').length
  return n === 1 ? '1 line' : `${n} lines`
}

export const register: Register = on => {
  on('ui.render', { component: 'AssistantMessage' }, ($, e, next) => {
    if (e.surface !== 'terminal' || e.props.isSummary) return next(e)
    const t = $.ui.resolve(e)
    const { Box } = t
    const columns = Math.max(10, e.viewport?.columns ?? 80)
    // The copy label puts the source on the clipboard as /copy does, and says so.
    const copy = async (source: string, surface: RenderSurface) => {
      const result = await $.ui.copy({ text: source, surface })
      $.ui.toast(result.isCopied ? `Copied ${lines(source)}` : `Not copied: ${result.reason}`)
    }
    const ctx: Ctx = {
      t,
      width: Math.max(10, columns - GUTTER),
      columns: codeLayout.flush ? columns : undefined,
      copy,
      keys: { n: 0 },
    }
    return (
      <Box flexDirection="column" marginTop={1}>
        {reply(ctx, parse(e.props.text), GUTTER, e.props.isFirstOfReply)}
      </Box>
    )
  })

  // Your own prompts (typed, or sent from the phone) on the Neovim view's faint blue tint with a
  // blue `❯`, in place of Claude Code's grey bar. Notifications, other agents'
  // messages keep the engine's drawing. (Your prompts arrive with isExpanded false in
  // the normal view and are drawn whole all the same, measured 2026-12-10.)
  on('ui.render', { component: 'UserMessage' }, ($, e, next) => {
    const own = e.props.origin.kind === 'composer' || e.props.origin.kind === 'bridge'
    if (e.surface !== 'terminal' || !own || e.props.text === '') return next(e)
    const { Box, Text } = $.ui.resolve(e)
    return (
      <Box width="100%" flexDirection="row" marginTop={1} backgroundColor={palette.prompt}>
        <Box width={GUTTER} flexShrink={0}>
          <Text color={palette.you} bold backgroundColor={palette.prompt}>
            ❯
          </Text>
        </Box>
        <Text backgroundColor={palette.prompt}>{e.props.text}</Text>
      </Box>
    )
  })

  // A fence in the reply while it streams (the finished reply is drawn above).
  on('ui.render', { component: 'CodeBlock' }, ($, e, next) => {
    if (e.surface !== 'terminal' || !e.props.isClosed) return next(e)
    const t = $.ui.resolve(e)
    const width = Math.max(10, (e.viewport?.columns ?? 80) - GUTTER)
    return codeBlock({ t, width }, e.props.language, e.props.source)
  })
}
