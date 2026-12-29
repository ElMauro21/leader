import { execFileSync } from "node:child_process";

export type Tmux = {
  /** The sessions that exist, with the seconds since each one last wrote to its terminal. */
  sessions(): Map<string, number>;
  /** Types text into a session, as if it were written there. */
  type(session: string, text: string): boolean;
  /** Presses Enter in a session. */
  enter(session: string): boolean;
  /**
   * Starts a session that runs one program in a folder, without tmux's own bar. When the
   * program ends its last screen is kept, so the session can be told ended and started again.
   */
  start(session: string, folder: string, program: string[]): boolean;
  /** Ends a session and what runs in it. */
  kill(session: string): boolean;
  /** The last lines a session wrote, a few of them above its screen included. */
  screen(session: string): string;
  /** Whether the program of a session ended and only its last screen was kept. */
  ended(session: string): boolean;
};

function quote(word: string): string {
  return /^[A-Za-z0-9_\-.,:/=@%+]+$/.test(word) ? word : `'${word.replaceAll("'", `'\\''`)}'`;
}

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
    start(session, folder, program) {
      const command = program.map(quote).join(" ");
      if (run("new-session", "-d", "-s", session, "-x", "200", "-y", "50", "-c", folder, command) === null) return false;
      for (const [option, value] of [["status", "off"], ["mouse", "on"], ["remain-on-exit", "on"]]) {
        run("set-option", "-t", target(session), option, value);
      }
      return true;
    },
    kill(session) {
      return run("kill-session", "-t", `=${session}`) !== null;
    },
    screen(session) {
      const text = run("capture-pane", "-p", "-S", "-50", "-t", target(session)) ?? "";
      return text.split("\n").filter((line) => line.trim()).slice(-6).join("\n");
    },
    ended(session) {
      return run("display-message", "-p", "-t", target(session), "#{pane_dead}")?.trim() === "1";
    },
  };
}
