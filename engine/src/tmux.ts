import { execFileSync } from "node:child_process";

export type Tmux = {
  /** The sessions that exist, with the seconds since each one last wrote to its terminal. */
  sessions(): Map<string, number>;
  /** Types text into a session, as if it were written there. */
  type(session: string, text: string): boolean;
  /** Presses Enter in a session. */
  enter(session: string): boolean;
};

/** tmux itself. `command` is how to call it, e.g. with a socket of its own. */
export function realTmux(command: string[] = ["tmux"]): Tmux {
  const [file, ...first] = command;
  const run = (...args: string[]): string | null => {
    try {
      return execFileSync(file, [...first, ...args], { encoding: "utf8", stdio: "pipe", timeout: 5000 });
    } catch {
      return null;
    }
  };
  const target = (session: string) => `=${session}:`;

  return {
    sessions() {
      const found = new Map<string, number>();
      const now = Math.floor(Date.now() / 1000);
      const out = run("list-windows", "-a", "-F", "#{session_name}\t#{window_activity}") ?? "";
      for (const line of out.split("\n")) {
        const [name, activity] = line.split("\t");
        if (!name || !activity) continue;
        const quiet = Math.max(0, now - Number(activity));
        found.set(name, Math.min(quiet, found.get(name) ?? quiet));
      }
      return found;
    },
    type(session, text) {
      const literal = text.endsWith(";") ? `${text.slice(0, -1)}\\;` : text;
      return run("send-keys", "-t", target(session), "-l", "--", literal) !== null;
    },
    enter(session) {
      return run("send-keys", "-t", target(session), "Enter") !== null;
    },
  };
}
