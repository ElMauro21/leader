import { execFileSync } from "node:child_process";

/** Docker Sandboxes: where an agent in sandbox mode runs, and what its network may reach. */
export type Sbx = {
  /** Whether a sandbox with this name was ever made. Null when sbx did not answer. */
  exists(name: string): boolean | null;
  /** Whether sandboxes may reach a host. Null when sbx did not say. */
  reaches(host: string): boolean | null;
  /** The hosts a sandbox was given, beyond what every sandbox reaches. Null when unreadable. */
  given(name: string): Set<string> | null;
  /** Lets one sandbox, or every sandbox when none is named, reach a host. Returns what went wrong. */
  allow(host: string, name?: string): string | null;
  /** Stops a sandbox and keeps it. */
  stop(name: string): void;
};

type Rule = { applies_to?: string; decision?: string; resource_type?: string; status?: string; resources?: string[] };

function parse(text: string): any {
  const start = text.search(/[[{]/);
  return start === -1 ? null : JSON.parse(text.slice(start));
}

/** sbx itself. */
export function realSbx(program = "sbx"): Sbx {
  const run = (args: string[], timeout = 15_000): { ok: boolean; out: string } => {
    try {
      return { ok: true, out: execFileSync(program, args, { encoding: "utf8", stdio: "pipe", timeout }) };
    } catch (error) {
      const failed = error as { stdout?: string; stderr?: string; message: string };
      return { ok: false, out: `${failed.stdout ?? ""}\n${failed.stderr ?? failed.message}` };
    }
  };

  return {
    exists(name) {
      const { ok, out } = run(["ls", "--json"]);
      if (!ok) return null;
      try {
        const data = parse(out);
        const list: { name?: string }[] = Array.isArray(data) ? data : (data?.sandboxes ?? []);
        return list.some((sandbox) => sandbox.name === name);
      } catch {
        return null;
      }
    },
    reaches(host) {
      const verdict = /\b(Allowed|Denied):/.exec(run(["policy", "check", "network", host]).out);
      return verdict ? verdict[1] === "Allowed" : null;
    },
    given(name) {
      const { ok, out } = run(["policy", "ls", "--json", "--type", "network"]);
      if (!ok) return null;
      try {
        const rules: Rule[] = parse(out)?.rules ?? [];
        const mine = rules.filter(
          (rule) => rule.applies_to === `sandbox:${name}` && rule.decision === "allow" && rule.status !== "inactive",
        );
        return new Set(mine.flatMap((rule) => rule.resources ?? []));
      } catch {
        return null;
      }
    },
    allow(host, name) {
      const { ok, out } = run(["policy", "allow", "network", ...(name ? ["--sandbox", name] : []), host]);
      return ok ? null : out.trim().split("\n").filter(Boolean)[0] ?? "sbx refused";
    },
    stop(name) {
      run(["stop", name], 30_000);
    },
  };
}
