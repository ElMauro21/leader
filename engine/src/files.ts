import { existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";

/** Reads a JSON file the engine keeps for itself. A missing or broken one starts over. */
export function readOwn<T>(file: string, empty: T): T {
  if (!existsSync(file)) return empty;
  try {
    return JSON.parse(readFileSync(file, "utf8"));
  } catch {
    return empty;
  }
}

/** Writes a file in one step, so a reader never finds half of it. */
export function writeWhole(file: string, text: string, mode = 0o644): void {
  mkdirSync(dirname(file), { recursive: true });
  const draft = `${file}.${process.pid}.tmp`;
  writeFileSync(draft, text, { mode });
  renameSync(draft, file);
}

/** Writes a JSON file that only its owner can read. */
export function writeOwn(file: string, value: unknown): void {
  writeWhole(file, JSON.stringify(value, null, 2) + "\n", 0o600);
}
