import { join } from "node:path";
import { readOwn, writeOwn } from "./files.ts";
import { describe, take } from "./inbox.ts";
import type { Team } from "./team.ts";

/**
 * Where an agent is, as its hooks tell it: in the middle of a turn, stopped in the middle of
 * one until the user answers it in its terminal, waiting at its prompt, gone, or never heard from.
 */
export type Turn = "unknown" | "open" | "asking" | "closed" | "ended";

export type HookAnswer = { status: number; body?: object };

type Turns = Record<string, { turn: Turn; at: string; note?: string }>;

const AFTER: Record<string, Turn | null> = {
  SessionStart: "closed",
  UserPromptSubmit: "open",
  PreToolUse: null,
  PostToolUse: null,
  Notification: null,
  Stop: "closed",
  SessionEnd: "ended",
};

function turnsFile(home: string): string {
  return join(home, "leader-turns.json");
}

/** Where an agent is right now. */
export function turnOf(home: string, agentId: string): Turn {
  return readOwn<Turns>(turnsFile(home), {})[agentId]?.turn ?? "unknown";
}

function setTurn(home: string, agentId: string, turn: Turn, note?: string): void {
  const turns = readOwn<Turns>(turnsFile(home), {});
  if (turns[agentId]?.turn === turn && turns[agentId]?.note === note) return;
  turns[agentId] = { turn, at: new Date().toISOString(), ...(note ? { note } : {}) };
  writeOwn(turnsFile(home), turns);
}

/** What an agent that is asking wants to know, as its terminal put it. */
export function askingNote(home: string, agentId: string): string | null {
  const found = readOwn<Turns>(turnsFile(home), {})[agentId];
  return found?.turn === "asking" ? (found.note ?? null) : null;
}

function waitsAtPrompt(body: Record<string, unknown>): boolean {
  return body.notification_type === "idle_prompt" || /waiting for your input/i.test(String(body.message ?? ""));
}

/**
 * Records what a hook says about an agent's turn.
 * A tool in use tells of a turn nobody announced, one that was running when the engine
 * started, or that the user answered an agent that was asking. After a turn ends, tools
 * left in the background still report, and mean nothing.
 */
export function noteHook(home: string, agentId: string, event: string, body: Record<string, unknown> = {}): void {
  if (event === "Notification") {
    if (waitsAtPrompt(body)) return setTurn(home, agentId, "closed");
    const note = String(body.message ?? "It needs you in its terminal.").replace(/\s+/g, " ").slice(0, 120);
    return setTurn(home, agentId, "asking", note);
  }
  const now = turnOf(home, agentId);
  if (event.endsWith("ToolUse") && (now === "unknown" || now === "asking")) return setTurn(home, agentId, "open");
  const turn = AFTER[event];
  if (turn) setTurn(home, agentId, turn);
}

/**
 * Answers a hook of an agent's session.
 * An agent that is about to stop with messages waiting is told to go on, with the messages
 * as the reason: that is how one reaches an agent that was busy.
 */
export function answerHook(
  home: string,
  team: Team,
  agentId: string,
  event: string,
  body: Record<string, unknown>,
): HookAnswer {
  if (!(event in AFTER) || !team.agents.some((agent) => agent.id === agentId)) return { status: 404 };
  if (event === "Stop") {
    const letters = take(home, agentId);
    if (letters.length > 0) {
      setTurn(home, agentId, "open");
      return { status: 200, body: { decision: "block", reason: describe(team, letters) } };
    }
  }
  noteHook(home, agentId, event, body);
  return { status: 204 };
}
