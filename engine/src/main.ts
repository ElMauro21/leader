import { existsSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { parseArgs } from "node:util";
import { startEngine } from "./server.ts";
import { readTeam } from "./team.ts";

function findRoot(start: string): string | null {
  let dir = resolve(start);
  while (!existsSync(join(dir, ".jsmhq/config.json"))) {
    const parent = dirname(dir);
    if (parent === dir) return null;
    dir = parent;
  }
  return dir;
}

function stop(message: string): never {
  console.error(`leader: ${message}`);
  process.exit(1);
}

const { values, positionals } = parseArgs({
  allowPositionals: true,
  options: { port: { type: "string" }, home: { type: "string" } },
});

const start = positionals[0] ?? ".";
const root = findRoot(start) ?? stop(`no .jsmhq/config.json found from ${resolve(start)} upwards`);
const team = readTeam(root);
const port = values.port === undefined ? team.project.port : Number(values.port);
if (!Number.isInteger(port) || port < 1 || port > 65535) stop(`${values.port} is not a port`);
const home = values.home ?? join(homedir(), ".jsmhq", team.project.id);

try {
  await startEngine({ root, home, port });
} catch (error) {
  if ((error as NodeJS.ErrnoException).code !== "EADDRINUSE") throw error;
  stop(`port ${port} is taken. Is JSM HQ still running for ${team.project.name}? Stop it, or pass --port.`);
}

const names = team.agents.map((agent) => agent.name).join(", ");
console.log(`leader engine: ${team.project.name} (${names}) on http://127.0.0.1:${port}/mcp`);
console.log(`plan: ${join(root, ".jsmhq/plan.json")}`);
for (const signal of ["SIGINT", "SIGTERM"] as const) process.on(signal, () => process.exit(0));
