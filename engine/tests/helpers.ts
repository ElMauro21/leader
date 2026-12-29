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
