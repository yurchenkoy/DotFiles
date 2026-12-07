// What the mod keeps in the session for its drawing (hooks/register.ts).

/** One row of the list of agents over the prompt box. */
export type AgentLine = {
  /** The agent's id, as `$.agent.list()` gives it. */
  id: string
  /** Its name, or the type it was started as (`Explore`). */
  name: string
  /** What it is doing, where it stands and since when: one line. */
  what: string
}

declare module 'claude-code' {
  interface PluginState {
    'nvim-reader': {
      /** The agents at work, oldest first. */
      agents: readonly AgentLine[]
      /** The list is not drawn for now: the rows it would lie on are in use. */
      isHeld: boolean
    }
  }
}
