import { setTimeout as sleep } from "node:timers/promises";
import { describe, putBack, take, waiting } from "./inbox.ts";
import { sessionOf, type Team } from "./team.ts";
import type { Tmux } from "./tmux.ts";
import { turnOf } from "./turns.ts";

export type Delivery = {
  home: string;
  team: Team;
  tmux: Tmux;
  /** How long a terminal must have been still before it is typed into. */
  quietSeconds?: number;
  /** How long to wait between typing a line and pressing Enter. */
  gapMs?: number;
  /** How long an agent has to start before Enter is pressed again. */
  submitWaitMs?: number;
};

const QUIET_SECONDS = 3;
const busy = new Set<string>();

async function typeTo(delivery: Delivery, agentId: string, session: string): Promise<void> {
  const { home, team, tmux } = delivery;
  const letters = take(home, agentId);
  if (!tmux.type(session, describe(team, letters))) {
    putBack(home, agentId, letters);
    return;
  }
  await sleep(delivery.gapMs ?? 200);
  tmux.enter(session);
  await sleep(delivery.submitWaitMs ?? 3000);
  if (turnOf(home, agentId) !== "open") tmux.enter(session);
}

/**
 * Types the waiting messages into every agent that can read them now: one with a session,
 * at its prompt, whose terminal has been still for a moment. The rest keep waiting; a busy
 * agent gets its messages when its turn ends, through its Stop hook.
 */
export async function deliver(delivery: Delivery): Promise<void> {
  const { home, team, tmux } = delivery;
  const pending = waiting(home).filter((agentId) => !busy.has(`${home}:${agentId}`));
  if (pending.length === 0) return;
  const sessions = tmux.sessions();
  await Promise.all(
    pending.map(async (agentId) => {
      const session = sessionOf(team, agentId, sessions);
      const turn = turnOf(home, agentId);
      if (!session || turn === "open" || turn === "asking" || turn === "ended") return;
      if ((sessions.get(session) ?? 0) < (delivery.quietSeconds ?? QUIET_SECONDS)) return;
      const key = `${home}:${agentId}`;
      busy.add(key);
      try {
        await typeTo(delivery, agentId, session);
      } finally {
        busy.delete(key);
      }
    }),
  );
}
