import { existsSync, readFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { parseArgs } from "node:util";
import { settleAsk } from "./asks.ts";
import { down, servedByAnother, up, type Launch, type Outcome } from "./launch.ts";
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

const COMMANDS = ["up", "down", "done", "dismiss"];

const { values, positionals } = parseArgs({
  allowPositionals: true,
  options: { home: { type: "string" }, note: { type: "string" } },
});
const [command, start = ".", askId] = positionals;
const root = findRoot(start);
if (!COMMANDS.includes(command) || !root) {
  const problem = root ? `use one of: ${COMMANDS.join(", ")}` : `no .jsmhq/config.json found from ${resolve(start)} upwards`;
  console.error(`leader: ${problem}`);
  process.exit(1);
}
const team = readTeam(root);
const home = values.home ?? join(homedir(), ".jsmhq", team.project.id);

if (command === "done" || command === "dismiss") {
  if (await servedByAnother(team, realTmux())) {
    console.error("leader: JSM HQ runs this project. Answer it there.");
    process.exit(1);
  }
  const ask = askId ? settleAsk(home, team, askId, command === "done" ? "done" : "dismissed", values.note) : null;
  if (!ask) {
    console.error(`leader: no open ask ${askId ?? ""}`.trimEnd());
    process.exit(1);
  }
  console.log(`${ask.id}: ${ask.status}`);
  process.exit(0);
}

function hasStatusLine(): boolean {
  try {
    return Boolean(JSON.parse(readFileSync(join(homedir(), ".claude", "settings.json"), "utf8")).statusLine);
  } catch {
    return false;
  }
}

const launch: Launch = {
  root,
  home,
  ownStatusLine: hasStatusLine(),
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
