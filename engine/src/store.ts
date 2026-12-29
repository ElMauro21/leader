import { randomBytes } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import type { Plan } from "./plan.ts";

function planFile(root: string): string {
  return join(root, ".jsmhq/plan.json");
}

/** Reads the plan of a project. A project without one starts with an empty backlog. */
export function readPlan(root: string): Plan {
  const file = planFile(root);
  if (!existsSync(file)) {
    return { boards: [{ id: "B1", title: "Backlog", status: "active", order: 0 }], tasks: [] };
  }
  try {
    const plan = JSON.parse(readFileSync(file, "utf8"));
    if (!Array.isArray(plan.boards) || !Array.isArray(plan.tasks)) throw new Error("no boards or tasks");
    return plan;
  } catch {
    throw new Error(`${file} could not be read. Nothing was changed. Tell the user.`);
  }
}

/** Writes the plan in one step, so a reader never finds half a file. */
export function writePlan(root: string, plan: Plan): void {
  const file = planFile(root);
  const draft = `${file}.${process.pid}.tmp`;
  writeFileSync(draft, JSON.stringify(plan, null, 2) + "\n");
  renameSync(draft, file);
}

/** The secret the agents of a project present. It is made the first time and never printed. */
export function agentToken(home: string): string {
  const file = join(home, "agent-token");
  if (existsSync(file)) return readFileSync(file, "utf8").trim();
  mkdirSync(home, { recursive: true });
  const token = randomBytes(24).toString("hex");
  writeFileSync(file, token, { mode: 0o600 });
  return token;
}
