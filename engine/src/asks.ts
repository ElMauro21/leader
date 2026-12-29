import { join } from "node:path";
import { readOwn, writeOwn } from "./files.ts";
import { post } from "./inbox.ts";
import type { Team } from "./team.ts";

/** Something an agent needs the user to do, which no agent can do itself. */
export type Ask = {
  id: string;
  fromId: string;
  taskId: string | null;
  title: string;
  details: string;
  /** Whether the agent can't go on without it. */
  waiting: boolean;
  status: "open" | "done" | "dismissed";
  note: string | null;
  at: string;
  closedAt: string | null;
};

export type NewAsk = { fromId: string; taskId: string | null; title: string; details: string; waiting: boolean };

const TITLE_LENGTH = 160;
const DETAILS_LENGTH = 4000;
const NOTE_LENGTH = 1000;
const CLOSED_KEPT = 100;
let made = 0;

function asksFile(home: string): string {
  return join(home, "action-items.json");
}

/** Everything the agents asked of the user, newest first. */
export function listAsks(home: string): Ask[] {
  const asks = readOwn<Ask[]>(asksFile(home), []);
  return Array.isArray(asks) ? asks : [];
}

function save(home: string, asks: Ask[]): void {
  const open = asks.filter((ask) => ask.status === "open");
  const closed = asks.filter((ask) => ask.status !== "open").slice(0, CLOSED_KEPT);
  writeOwn(asksFile(home), [...open, ...closed].sort((a, b) => b.at.localeCompare(a.at)));
}

/** Leaves something for the user to do. */
export function addAsk(home: string, input: NewAsk): Ask {
  const title = input.title.trim().replace(/\s+/g, " ").slice(0, TITLE_LENGTH);
  const details = input.details.trim().slice(0, DETAILS_LENGTH);
  if (!title) throw new Error("Give it a short title: what the user has to do.");
  if (!details) throw new Error("Write the steps in details, so the user knows exactly what to do.");
  const ask: Ask = {
    id: `ai${Date.now().toString(36)}${++made}`,
    fromId: input.fromId,
    taskId: input.taskId,
    title,
    details,
    waiting: input.waiting,
    status: "open",
    note: null,
    at: new Date().toISOString(),
    closedAt: null,
  };
  save(home, [ask, ...listAsks(home)]);
  return ask;
}

/**
 * The user did what was asked, or decided not to. The agent that asked is told either way.
 * An ask that is not open, or does not exist, is left alone.
 */
export function settleAsk(home: string, team: Team, id: string, status: "done" | "dismissed", note?: string): Ask | null {
  const asks = listAsks(home);
  const ask = asks.find((candidate) => candidate.id === id && candidate.status === "open");
  if (!ask) return null;
  ask.status = status;
  ask.note = note?.trim().slice(0, NOTE_LENGTH) || null;
  ask.closedAt = new Date().toISOString();
  save(home, asks);
  if (team.agents.some((agent) => agent.id === ask.fromId)) {
    const said = ask.note ? ` Note from the user: ${ask.note}${/[.!?]$/.test(ask.note) ? "" : "."}` : "";
    const text =
      status === "done"
        ? `The user did what you asked: "${ask.title}".${said} Go on with it.`
        : `The user will not do what you asked: "${ask.title}".${said} Go on without it, or find another way.`;
    post(home, ask.fromId, { from: null, text });
  }
  return ask;
}
