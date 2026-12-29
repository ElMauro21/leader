import { cpSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { Plan } from "../src/plan.ts";

const demo = join(import.meta.dirname, "../../tests/fixtures/demo");

/** A copy of the demo project that a test may change. */
export function copyDemo(): string {
  const root = mkdtempSync(join(tmpdir(), "leader-demo-"));
  cpSync(demo, root, { recursive: true });
  return root;
}

export function emptyHome(): string {
  return mkdtempSync(join(tmpdir(), "leader-home-"));
}

export function planOf(root: string): Plan {
  return JSON.parse(readFileSync(join(root, ".jsmhq/plan.json"), "utf8"));
}

export function writePlanText(root: string, text: string): void {
  writeFileSync(join(root, ".jsmhq/plan.json"), text);
}

/** A tmux that remembers what it was asked and runs nothing. */
export function fakeTmux(quiet: Record<string, number> = {}, lastScreens: Record<string, string> = {}) {
  const sessions = new Map(Object.entries(quiet));
  const over = new Set(Object.keys(lastScreens));
  const typed: [string, string][] = [];
  const started: { session: string; folder: string; program: string[] }[] = [];
  const killed: string[] = [];
  return {
    typed,
    started,
    killed,
    sessions: () => new Map(sessions),
    type: (session: string, text: string) => typed.push([session, text]) > 0,
    enter: (session: string) => typed.push([session, "<enter>"]) > 0,
    /** The program of a session ends, and its last screen is kept. */
    end: (session: string) => void over.add(session),
    start: (session: string, folder: string, program: string[]) => {
      started.push({ session, folder, program });
      sessions.set(session, 0);
      over.delete(session);
      return true;
    },
    kill: (session: string) => {
      killed.push(session);
      over.delete(session);
      return sessions.delete(session);
    },
    screen: (session: string) => lastScreens[session] ?? "",
    ended: (session: string) => sessions.has(session) && over.has(session),
  };
}
