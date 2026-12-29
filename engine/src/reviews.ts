import { execFile } from "node:child_process";
import { join } from "node:path";
import { promisify } from "node:util";
import { writeOwn } from "./files.ts";
import { taskIdOf } from "./github.ts";
import { findTask, type Plan } from "./plan.ts";

/** An open pull request, with what it takes to tell which one goes first. */
export type OpenPullRequest = {
  number: number;
  title: string;
  branch: string;
  draft: boolean;
  /** MERGEABLE, CONFLICTING, or UNKNOWN while GitHub is still working it out. */
  mergeable: string;
  body: string;
  files: string[];
  commits: string[];
};

/** A pull request that has to be merged before another one, and why. */
export type Before = { number: number; why: string };

/**
 * A pull request in the order to review it. `ready` can be reviewed now; `wait` goes after
 * the ones in `after`; `conflict` has conflicts with its base; `draft` is not finished.
 */
export type Review = {
  number: number;
  title: string;
  taskId: string | null;
  branch: string;
  state: "ready" | "wait" | "conflict" | "draft";
  after: Before[];
};

/** Lists the open pull requests of a repository. */
export type ListOpenPullRequests = (repo: string) => Promise<OpenPullRequest[]>;

type Listed = {
  number: number;
  title: string;
  headRefName: string;
  isDraft: boolean;
  mergeable: string;
  body: string;
  files: { path: string }[] | null;
  commits: { oid: string }[] | null;
};

/**
 * Asks GitHub with the `gh` command and the user's own login. It asks for 30 at most:
 * GitHub refuses a list of 50 with their files and commits as too large a question.
 */
export const ghOpenPullRequests: ListOpenPullRequests = async (repo) => {
  const fields = "number,title,headRefName,isDraft,mergeable,body,files,commits";
  const args = ["pr", "list", "--repo", repo, "--state", "open", "--limit", "30", "--json", fields];
  const { stdout } = await promisify(execFile)("gh", args, { timeout: 30_000, maxBuffer: 16 * 1024 * 1024 });
  return (JSON.parse(stdout) as Listed[]).map((pr) => ({
    number: pr.number,
    title: pr.title,
    branch: pr.headRefName,
    draft: pr.isDraft,
    mergeable: pr.mergeable,
    body: pr.body ?? "",
    files: (pr.files ?? []).map((file) => file.path),
    commits: (pr.commits ?? []).map((commit) => commit.oid),
  }));
};

/** The pull requests a body names as "Depends on #12" or "depends on: #12, #14". */
export function dependsOn(body: string): number[] {
  const found: number[] = [];
  for (const match of body.matchAll(/depends\s+on:?\s*(#\d+(?:\s*(?:,|&|and|y)\s*#\d+)*)/gi)) {
    for (const number of match[1].matchAll(/#(\d+)/g)) found.push(Number(number[1]));
  }
  return found;
}

function builtOn(pr: OpenPullRequest, other: OpenPullRequest): boolean {
  const theirs = new Set(other.commits);
  return pr.commits.some((oid) => theirs.has(oid)) && pr.commits.some((oid) => !theirs.has(oid));
}

function shared(pr: OpenPullRequest, other: OpenPullRequest): string | null {
  const theirs = new Set(other.files);
  const both = pr.files.filter((file) => theirs.has(file));
  if (both.length === 0) return null;
  return both.length === 1 ? `shares ${both[0]}` : `shares ${both.length} files`;
}

function reasons(pr: OpenPullRequest, other: OpenPullRequest, plan: Plan): string[] {
  const why: string[] = [];
  if (dependsOn(pr.body).includes(other.number)) why.push("depends on it");
  if (builtOn(pr, other)) why.push("built on it");
  const task = findTask(plan, taskIdOf(pr.title) ?? "");
  const theirs = findTask(plan, taskIdOf(other.title) ?? "");
  if (task && theirs && task.needs.some((id) => id.toLowerCase() === theirs.id.toLowerCase())) {
    why.push(`its task needs ${theirs.id}`);
  }
  const files = other.number < pr.number ? shared(pr, other) : null;
  if (files) why.push(files);
  return why;
}

/**
 * Puts the open pull requests in the order to review them. One goes after another when it
 * says it depends on it, is built on its commits, belongs to a task that needs the other's
 * task, or changes a file an older one changes too: merging the older one first leaves any
 * conflict on the newer branch, whose author fixes it before the review. Inside that order
 * the oldest comes first.
 */
export function order(prs: OpenPullRequest[], plan: Plan): Review[] {
  const reviews = new Map<number, Review>();
  for (const pr of prs) {
    const after: Before[] = [];
    for (const other of prs) {
      if (other.number === pr.number) continue;
      const why = reasons(pr, other, plan);
      if (why.length > 0) after.push({ number: other.number, why: why.join(", ") });
    }
    after.sort((a, b) => a.number - b.number);
    const state = pr.draft ? "draft" : pr.mergeable === "CONFLICTING" ? "conflict" : after.length > 0 ? "wait" : "ready";
    reviews.set(pr.number, { number: pr.number, title: pr.title, taskId: taskIdOf(pr.title), branch: pr.branch, state, after });
  }

  const left = [...reviews.values()].sort((a, b) => a.number - b.number);
  const placed = new Set<number>();
  const ordered: Review[] = [];
  while (left.length > 0) {
    const free = left.findIndex((review) => review.after.every((before) => placed.has(before.number)));
    const [next] = left.splice(free === -1 ? 0 : free, 1);
    placed.add(next.number);
    ordered.push(next);
  }
  return ordered;
}

/** Where the order of a project's reviews is kept, for the board to read. */
export function reviewsFile(home: string): string {
  return join(home, "leader-reviews.json");
}

/** Keeps the order of the reviews, and when it was worked out, in seconds since 1970. */
export function writeReviews(home: string, reviews: Review[], now = Date.now()): void {
  writeOwn(reviewsFile(home), { at: Math.floor(now / 1000), reviews });
}
