import { execFileSync } from "node:child_process";
import { existsSync } from "node:fs";
import { connect } from "node:net";
import { join } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";
import { MCP_CONFIG, writeAgentFiles } from "./agentFiles.ts";
import type { Sbx } from "./sbx.ts";
import { agentToken } from "./store.ts";
import { engineSession, newSessionName, readTeam, sessionOf, type Agent, type Team } from "./team.ts";
import type { Tmux } from "./tmux.ts";

export type Launch = {
  root: string;
  home: string;
  tmux: Tmux;
  sbx: Sbx;
  /** The program that serves the project, e.g. `node main.ts`. The project folder is added. */
  engine: string[];
  /** The programs an agent's session runs. */
  claude?: string;
  sbxProgram?: string;
  /** Whether something already listens on the project's port. */
  portAnswers?: (port: number) => Promise<boolean>;
  /** How long a new session has to prove it stays up. */
  settleMs?: number;
  /** How long a new sandbox has to appear before its sites are given. */
  sandboxWaitMs?: number;
  tell?: (outcome: Outcome) => void;
  /** The user already has a status line in Claude Code: it is kept, and usage is not read. */
  ownStatusLine?: boolean;
};

export type Outcome = {
  who: string;
  result: "started" | "running" | "stopped" | "off" | "failed" | "left";
  detail?: string;
};

const SANDBOX_BROWSER = "/usr/local/bin/xdg-open";

/** Whether something accepts connections on a port of this computer. */
export function portAnswers(port: number): Promise<boolean> {
  return new Promise((resolve) => {
    const socket = connect({ port, host: "127.0.0.1" });
    const done = (answer: boolean) => {
      socket.destroy();
      resolve(answer);
    };
    socket.setTimeout(1000, () => done(false));
    socket.once("connect", () => done(true));
    socket.once("error", () => done(false));
  });
}

/** The folder an agent works in: its own, or the one beside the project's token. */
export function workspaceOf(home: string, agent: Agent): string {
  return agent.workspacePath ?? join(home, agent.id);
}

function prepareWorkspace(root: string, folder: string, agent: Agent): void {
  if (existsSync(folder)) return;
  if (agent.workspacePath) throw new Error(`Folder not found: ${folder}.`);
  const git = (args: string[], cwd?: string) =>
    execFileSync("git", args, { cwd, encoding: "utf8", stdio: "pipe", timeout: 300_000 }).trim();
  git(["clone", "--quiet", root, folder]);
  try {
    git(["remote", "set-url", "origin", git(["remote", "get-url", "origin"], root)], folder);
  } catch {
    return;
  }
}

/**
 * How Claude Code is told to go on with a conversation: the one its last screen names, as
 * in `claude --resume <id>`, or the latest of its folder.
 */
export function resumeArgs(lastScreen: string): string[] {
  const id = /--resume\s+([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})\b/.exec(lastScreen)?.[1];
  return id ? ["--resume", id] : ["--continue"];
}

/**
 * The program an agent's session runs: Claude Code here, or inside its sandbox.
 * `resume` makes it go on with a conversation instead of starting a new one.
 */
export function agentProgram(
  launch: Launch,
  agent: Agent,
  session: string,
  folder: string,
  isNew: boolean,
  resume: string[] = [],
): string[] {
  const model = agent.model && !/^default$/i.test(agent.model) ? ["--model", agent.model] : [];
  const args = ["--mcp-config", MCP_CONFIG, ...model, ...resume];
  if (agent.mode === "local") return [launch.claude ?? "claude", ...args];
  const { cpus, memoryGb } = agent.sandbox;
  const size = isNew
    ? [...(cpus ? ["--cpus", String(cpus)] : []), ...(memoryGb ? ["--memory", `${Math.round(memoryGb * 1024)}m`] : [])]
    : [];
  const browser = ["-e", `BROWSER=${SANDBOX_BROWSER}`];
  return [launch.sbxProgram ?? "sbx", "run", "--name", session, ...size, ...browser, "claude", folder, "--", ...args];
}

function letSandboxesCall(sbx: Sbx, port: number): void {
  for (const host of [`localhost:${port}`, `host.docker.internal:${port}`]) {
    if (sbx.reaches(host) === true) continue;
    const problem = sbx.allow(host);
    if (problem) throw new Error(`Sandboxes can't be let to reach ${host}: ${problem}`);
  }
}

function giveSites(sbx: Sbx, session: string, agent: Agent): string | null {
  const given = sbx.given(session);
  if (!given) return "its sites could not be read from sbx, so none was added";
  const problems = agent.sandbox.allow
    .filter((host) => !given.has(host))
    .map((host) => sbx.allow(host, session))
    .filter((problem) => problem !== null);
  return problems.length > 0 ? `some sites were not given: ${problems.join("; ")}` : null;
}

/**
 * Whether something that is not leader's engine serves the project: JSM HQ.
 * While it does, leader starts nothing and writes nothing for that project.
 */
export async function servedByAnother(
  team: Team,
  tmux: Pick<Tmux, "sessions">,
  answers: (port: number) => Promise<boolean> = portAnswers,
): Promise<boolean> {
  return !tmux.sessions().has(engineSession(team)) && (await answers(team.project.port));
}

async function startEngine(launch: Launch, team: Team): Promise<Outcome> {
  const who = "engine";
  const session = engineSession(team);
  const answers = launch.portAnswers ?? portAnswers;
  const { port } = team.project;
  const left = launch.tmux.sessions().has(session);
  if (left && !launch.tmux.ended(session)) return { who, result: "running" };
  if (left) launch.tmux.kill(session);
  if (await servedByAnother(team, launch.tmux, answers)) {
    return { who, result: "left", detail: `port ${port} already answers: JSM HQ runs this project` };
  }
  if (!launch.tmux.start(session, launch.root, [...launch.engine, launch.root])) {
    return { who, result: "failed", detail: "tmux could not start its session" };
  }
  for (let waited = 0; waited < 50; waited++) {
    if (await answers(port)) return { who, result: "started" };
    if (!launch.tmux.sessions().has(session) || launch.tmux.ended(session)) break;
    await sleep(100);
  }
  const detail = launch.tmux.screen(session) || "it stopped at once";
  launch.tmux.kill(session);
  return { who, result: "failed", detail };
}

async function startAgent(launch: Launch, team: Team, agent: Agent, token: string): Promise<Outcome> {
  const who = agent.name;
  const { tmux, sbx } = launch;
  try {
    const left = sessionOf(team, agent.id, tmux.sessions());
    if (left && !tmux.ended(left)) return { who, result: "running" };
    if (agent.cli !== "claude") throw new Error(`leader starts Claude Code only, and ${agent.name} uses ${agent.cli}.`);
    const resume = left ? resumeArgs(tmux.screen(left)) : [];
    if (left) tmux.kill(left);
    const session = newSessionName(team, agent.id);
    const folder = workspaceOf(launch.home, agent);
    prepareWorkspace(launch.root, folder, agent);
    writeAgentFiles(folder, agent, team, token, launch.ownStatusLine ? null : launch.home);

    const inSandbox = agent.mode === "sandbox";
    const existed = inSandbox ? sbx.exists(session) : null;
    if (inSandbox) {
      if (existed === null) throw new Error("sbx did not answer. Is Docker running, and are you signed in (`sbx login`)?");
      letSandboxesCall(sbx, team.project.port);
    }
    const program = agentProgram(launch, agent, session, folder, existed === false, resume);
    if (!tmux.start(session, folder, program)) throw new Error("tmux could not start its session.");
    await sleep(launch.settleMs ?? 1500);
    if (!tmux.sessions().has(session) || tmux.ended(session)) {
      tmux.kill(session);
      throw new Error(`it stopped at once. Run it yourself to see why: cd ${folder} && ${program.join(" ")}`);
    }
    const back = left ? { detail: "its session had ended: it goes on with the same conversation" } : {};
    if (!inSandbox) return { who, result: "started", ...back };

    const until = Date.now() + (launch.sandboxWaitMs ?? 90_000);
    while (existed === false && !sbx.exists(session) && Date.now() < until) await sleep(2000);
    const problem = giveSites(sbx, session, agent);
    return { who, result: "started", ...back, ...(problem ? { detail: problem } : {}) };
  } catch (error) {
    return { who, result: "failed", detail: error instanceof Error ? error.message : String(error) };
  }
}

/**
 * Wakes the team of a project: the engine first, then every agent that has no session.
 * What already runs is left as it is, so this is safe to call every time the view opens.
 * An agent whose program ended, with its last screen still kept by tmux, is started again
 * and goes on with the conversation it had.
 * When something else serves the project's port, the team is left to it and nothing starts.
 */
export async function up(launch: Launch): Promise<Outcome[]> {
  const team = readTeam(launch.root);
  const tell = launch.tell ?? (() => {});
  const engine = await startEngine(launch, team);
  tell(engine);
  if (engine.result === "left" || engine.result === "failed") return [engine];
  const token = agentToken(launch.home);
  const agents = await Promise.all(
    team.agents.map(async (agent) => {
      const outcome = await startAgent(launch, team, agent, token);
      tell(outcome);
      return outcome;
    }),
  );
  return [engine, ...agents];
}

/** Sends the team home: ends every agent's session, stops its sandbox, and ends the engine. */
export function down(launch: Launch): Outcome[] {
  const team = readTeam(launch.root);
  const sessions = launch.tmux.sessions();
  const outcomes: Outcome[] = team.agents.map((agent) => {
    const session = sessionOf(team, agent.id, sessions);
    if (!session) return { who: agent.name, result: "off" };
    launch.tmux.kill(session);
    if (agent.mode === "sandbox") launch.sbx.stop(session);
    return { who: agent.name, result: "stopped" };
  });
  const engine = engineSession(team);
  const ran = sessions.has(engine) && launch.tmux.kill(engine);
  return [...outcomes, { who: "engine", result: ran ? "stopped" : "off" }];
}
