import { readFileSync } from "node:fs";
import { join } from "node:path";

export type Agent = { id: string; name: string; role: string; isLead: boolean };

export type Team = { project: { id: string; name: string; repo: string | null; port: number }; agents: Agent[] };

const DEFAULT_PORT = 7420;
const SESSION_PREFIXES = ["leader", "hq"];

function slug(text: string): string {
  return (
    text
      .toLowerCase()
      .replace(/[^a-z0-9]+/g, "-")
      .replace(/^-|-$/g, "") || "project"
  );
}

/** Reads the project and its team from `.jsmhq/config.json`. */
export function readTeam(root: string): Team {
  const file = join(root, ".jsmhq/config.json");
  const config = JSON.parse(readFileSync(file, "utf8"));
  const project = config.project ?? {};
  const name = String(project.name ?? project.id ?? "project");
  const agents: Agent[] = (config.team ?? []).map((agent: Record<string, unknown>) => ({
    id: String(agent.id),
    name: String(agent.name ?? agent.id),
    role: String(agent.role ?? ""),
    isLead: agent.isLead === true,
  }));
  return {
    project: {
      id: slug(String(project.id ?? name)),
      name,
      repo: /^[\w.-]+\/[\w.-]+$/.test(String(project.repo)) ? String(project.repo) : null,
      port: Number(project.hqPort) || DEFAULT_PORT,
    },
    agents,
  };
}

/** An agent by id or by name, in any letter case. "lead" is the lead. */
export function findAgent(team: Team, ref: string): Agent {
  const wanted = ref.trim().toLowerCase();
  const agent =
    wanted === "lead"
      ? team.agents.find((candidate) => candidate.isLead)
      : team.agents.find((candidate) => candidate.id === wanted || candidate.name.toLowerCase() === wanted);
  if (!agent) throw new Error(`No agent "${ref.trim()}". Team: ${team.agents.map((a) => a.id).join(", ")}.`);
  return agent;
}

/** The tmux session of an agent, under any of the names the view knows, if it has one. */
export function sessionOf(team: Team, agentId: string, sessions: { has(name: string): boolean }): string | null {
  const names = SESSION_PREFIXES.map((prefix) => `${prefix}-${team.project.id}-${agentId}`);
  return names.find((name) => sessions.has(name)) ?? null;
}

/** Whether an agent has a tmux session. */
export function isRunning(team: Team, agentId: string, sessions: { has(name: string): boolean }): boolean {
  return sessionOf(team, agentId, sessions) !== null;
}
