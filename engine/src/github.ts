import { execFile } from "node:child_process";
import { join } from "node:path";
import { promisify } from "node:util";
import { readOwn, writeOwn } from "./files.ts";
import { post } from "./inbox.ts";
import { findTask } from "./plan.ts";
import { readPlan, writePlan } from "./store.ts";
import type { Team } from "./team.ts";

export type PullRequest = {
  number: number;
  title: string;
  state: "OPEN" | "MERGED" | "CLOSED";
  /** MERGEABLE, CONFLICTING, or UNKNOWN while GitHub is still working it out. */
  mergeable: string;
};

/** Lists the latest pull requests of a repository. */
export type ListPullRequests = (repo: string) => Promise<PullRequest[]>;

type Seen = "open" | "conflict" | "merged" | "closed";

const REMEMBERED = 300;

/** Asks GitHub with the `gh` command and the user's own login. */
export const ghPullRequests: ListPullRequests = async (repo) => {
  const args = ["pr", "list", "--repo", repo, "--state", "all", "--limit", "40"];
  const { stdout } = await promisify(execFile)("gh", [...args, "--json", "number,title,state,mergeable"], {
    timeout: 20_000,
  });
  return JSON.parse(stdout);
};

/** The task a pull request belongs to: the id in brackets that opens its title. */
export function taskIdOf(title: string): string | null {
  return /^\[([a-z0-9]+-t\d+)\]/i.exec(title)?.[1] ?? null;
}

function stateOf(pr: PullRequest, before: Seen | undefined): Seen {
  if (pr.state === "MERGED") return "merged";
  if (pr.state === "CLOSED") return "closed";
  if (pr.mergeable === "CONFLICTING") return "conflict";
  if (pr.mergeable === "UNKNOWN" && before === "conflict") return "conflict";
  return "open";
}

/**
 * Brings the board in line with the pull requests, and tells who needs to know:
 * the lead when one is merged, its author when one conflicts with main.
 * The first look at a project only updates the board, so old news is not told again.
 */
export function follow(root: string, home: string, team: Team, prs: PullRequest[]): void {
  const file = join(home, "leader-prs.json");
  const before = readOwn<Record<string, Seen> | null>(file, null);
  const seen = { ...before };
  const plan = readPlan(root);
  const lead = team.agents.find((agent) => agent.isLead);
  let changed = false;

  for (const pr of prs) {
    const was = seen[pr.number];
    const now = stateOf(pr, was);
    seen[pr.number] = now;
    const task = findTask(plan, taskIdOf(pr.title) ?? "");

    if (task && now === "merged" && task.status !== "done") {
      task.status = "done";
      task.prNumber = pr.number;
      changed = true;
    }
    if (task && (now === "open" || now === "conflict")) {
      if (task.status === "todo" || task.status === "in-progress") {
        task.status = "in-review";
        changed = true;
      }
      if (task.status === "in-review" && task.prNumber !== pr.number) {
        task.prNumber = pr.number;
        changed = true;
      }
    }
    if (!before || was === now) continue;

    if (now === "merged" && lead) {
      const done = task ? `; ${task.id} is done` : "";
      const text = `PR #${pr.number} (${pr.title}) was merged${done}. Assign the next task if anything is waiting.`;
      post(home, lead.id, { from: null, text });
    }
    if (now === "conflict" && task?.ownerId) {
      const text = `Your PR #${pr.number} has conflicts with main. Pull main, merge it into your branch, fix the conflicts and push.`;
      post(home, task.ownerId, { from: null, text });
    }
  }

  if (changed) writePlan(root, plan);
  const latest = Object.entries(seen).sort(([a], [b]) => Number(b) - Number(a));
  const kept = Object.fromEntries(latest.slice(0, REMEMBERED));
  if (JSON.stringify(kept) !== JSON.stringify(before)) writeOwn(file, kept);
}
