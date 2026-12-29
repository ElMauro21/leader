import { existsSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { parseArgs } from "node:util";
import { down, up, type Launch, type Outcome } from "./launch.ts";
import { realSbx } from "./sbx.ts";
import { readTeam } from "./team.ts";
import { realTmux } from "./tmux.ts";

function findRoot(start: string): string | null {
  let dir = resolve(start);
  while (!existsSync(join(dir, ".jsmhq/config.json"))) {
    const parent = dirname(dir);
    if (parent === dir) return null;
    dir = parent;
  }
  return dir;
}

function line(outcome: Outcome): string {
  return `${outcome.who}: ${outcome.result}${outcome.detail ? ` (${outcome.detail})` : ""}`;
}

const { values, positionals } = parseArgs({ allowPositionals: true, options: { home: { type: "string" } } });
const [command, start = "."] = positionals;
const root = findRoot(start);
if ((command !== "up" && command !== "down") || !root) {
  console.error(root ? "leader: use `up` or `down`" : `leader: no .jsmhq/config.json found from ${resolve(start)} upwards`);
  process.exit(1);
}

const launch: Launch = {
  root,
  home: values.home ?? join(homedir(), ".jsmhq", readTeam(root).project.id),
  tmux: realTmux(),
  sbx: realSbx(),
  engine: [process.execPath, join(import.meta.dirname, "main.ts")],
  tell: (outcome) => console.log(line(outcome)),
};

if (command === "down") {
  for (const outcome of down(launch)) console.log(line(outcome));
  process.exit(0);
}
const outcomes = await up(launch);
process.exit(outcomes.some((outcome) => outcome.result === "failed") ? 2 : 0);
