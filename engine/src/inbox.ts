import { join } from "node:path";
import { readOwn, writeOwn } from "./files.ts";
import type { Team } from "./team.ts";

/** A message waiting for an agent. `from` is the agent who wrote it, or null for the engine itself. */
export type Letter = { from: string | null; text: string; at?: string };

type Inbox = Record<string, Letter[]>;

const TEXT_LENGTH = 2000;
const PREFIX = "[HQ]";
const REPLY_HINT = "  (Reply with send_message only if a reply is needed.)";

function inboxFile(home: string): string {
  return join(home, "leader-inbox.json");
}

function save(home: string, inbox: Inbox): void {
  const kept = Object.entries(inbox).filter(([, letters]) => letters.length > 0);
  writeOwn(inboxFile(home), Object.fromEntries(kept));
}

/** Leaves a message for an agent. It stays on disk until it is delivered. */
export function post(home: string, to: string, letter: Letter): void {
  const text = letter.text.trim().slice(0, TEXT_LENGTH);
  if (!text) throw new Error("The message is empty.");
  const inbox = readOwn<Inbox>(inboxFile(home), {});
  inbox[to] = [...(inbox[to] ?? []), { from: letter.from, text, at: new Date().toISOString() }];
  save(home, inbox);
}

/** Takes every message that waits for an agent. They are no longer waiting. */
export function take(home: string, agentId: string): Letter[] {
  const inbox = readOwn<Inbox>(inboxFile(home), {});
  const letters = inbox[agentId] ?? [];
  if (letters.length > 0) {
    delete inbox[agentId];
    save(home, inbox);
  }
  return letters;
}

/** Returns messages that could not be delivered, ahead of any that came meanwhile. */
export function putBack(home: string, agentId: string, letters: Letter[]): void {
  const inbox = readOwn<Inbox>(inboxFile(home), {});
  inbox[agentId] = [...letters, ...(inbox[agentId] ?? [])];
  save(home, inbox);
}

/** The agents that have messages waiting. */
export function waiting(home: string): string[] {
  return Object.keys(readOwn<Inbox>(inboxFile(home), {}));
}

/** Messages as the single line an agent reads: typing a line break would send it early. */
export function describe(team: Team, letters: Letter[]): string {
  const lines = letters.map((letter) => {
    if (letter.from === null) return `${PREFIX} ${letter.text}`;
    const name = team.agents.find((agent) => agent.id === letter.from)?.name ?? letter.from;
    return `${PREFIX} Message from ${name}: ${letter.text}`;
  });
  const hint = letters.some((letter) => letter.from !== null) ? REPLY_HINT : "";
  return (lines.join("  ·  ") + hint).replace(/\s*\n\s*/g, " ");
}
