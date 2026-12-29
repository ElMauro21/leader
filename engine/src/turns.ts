import { join } from "node:path";
import { readOwn, writeOwn } from "./files.ts";
import { describe, take } from "./inbox.ts";
import type { Team } from "./team.ts";

/**
 * Where an agent is, as its hooks tell it: in the middle of a turn, waiting at its prompt,
 * gone, or never heard from.
 */
export type Turn = "unknown" | "open" | "closed" | "ended";

export type HookAnswer = { status: number; body?: object };

type Turns = Record<string, { turn: Turn; at: string }>;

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

function setTurn(home: string, agentId: string, turn: Turn): void {
  const turns = readOwn<Turns>(turnsFile(home), {});
  if (turns[agentId]?.turn === turn) return;
  turns[agentId] = { turn, at: new Date().toISOString() };
  writeOwn(turnsFile(home), turns);
}

function waitsAtPrompt(body: Record<string, unknown>): boolean {
  return body.notification_type === "idle_prompt" || /waiting for your input/i.test(String(body.message ?? ""));
}

/**
 * Records what a hook says about an agent's turn.
 * A tool in use only tells of a turn nobody announced: one that was running when the engine
 * started. After a turn ends, tools left in the background still report, and mean nothing.
 */
export function noteHook(home: string, agentId: string, event: string, body: Record<string, unknown> = {}): void {
  if (event === "Notification" && waitsAtPrompt(body)) return setTurn(home, agentId, "closed");
  if (event.endsWith("ToolUse") && turnOf(home, agentId) === "unknown") return setTurn(home, agentId, "open");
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
