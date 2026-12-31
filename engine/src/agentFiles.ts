import { existsSync, lstatSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join, relative, resolve, sep } from "node:path";
import type { Agent, Team } from "./team.ts";

const ROLE_FILE = ".jsmhq-role.md";
const SETTINGS_FILE = ".claude/settings.local.json";
const MCP_FILE = ".claude/hq-mcp.json";
const HOOK_MARK = "# jsmhq-hook";
const USAGE_MARK = "# leader-usage";
const HOOK_EVENTS = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Notification", "Stop", "SessionEnd"];

/** The file a session reads to find the team tools, as its `--mcp-config`. */
export const MCP_CONFIG = MCP_FILE;

type Hook = { type: string; command: string; timeout?: number };
type HookGroup = { matcher?: string; hooks: Hook[] };
type StatusLine = { type: string; command: string };
type Settings = {
  hooks?: Record<string, HookGroup[]>;
  permissions?: { allow?: string[] };
  statusLine?: StatusLine;
  [key: string]: unknown;
};

function isLink(path: string): boolean {
  try {
    return lstatSync(path).isSymbolicLink();
  } catch {
    return false;
  }
}

/**
 * Where a file of an agent's folder really is. An agent in a sandbox can write its own
 * folder, so a link planted there must never lead this computer to write somewhere else.
 */
function inside(folder: string, file: string): string {
  const root = resolve(folder);
  const path = resolve(root, file);
  const parts = relative(root, path).split(sep);
  if (parts[0] === ".." || parts[0] === "") throw new Error(`${file} is outside ${folder}.`);
  let walked = root;
  for (const part of parts.slice(0, -1)) {
    walked = join(walked, part);
    if (isLink(walked)) throw new Error(`${walked} is a link. Remove it and start again.`);
  }
  return path;
}

function writeInside(folder: string, file: string, text: string, mode = 0o644): void {
  const path = inside(folder, file);
  mkdirSync(dirname(path), { recursive: true });
  inside(folder, file);
  if (isLink(path)) rmSync(path);
  writeFileSync(path, text, { mode });
}

function readInside(folder: string, file: string): string | null {
  const path = inside(folder, file);
  return existsSync(path) && !isLink(path) ? readFileSync(path, "utf8") : null;
}

/** The address an agent calls the engine at: a sandbox reaches this computer by another name. */
export function engineUrl(agent: Agent, port: number): string {
  return `http://${agent.mode === "sandbox" ? "host.docker.internal" : "127.0.0.1"}:${port}`;
}

/** What an agent reads when its session starts: who it is, its team, the rules and its tools. */
export function roleText(agent: Agent, team: Team): string {
  const members = team.agents.map((member) => {
    const marks = `${member.isLead ? " (lead)" : ""}${member.id === agent.id ? " ← you" : ""}`;
    return `- ${member.name} — ${member.role}${marks}`;
  });
  const rules = agent.isLead
    ? [
        "You plan the work and give it to the team. You never write app code.",
        "Keep tasks small: one task is one branch and one pull request. Give each the files it may edit and how to know it is done.",
        "Assign only to agents that are running and free: check with list_workers.",
        "The user merges pull requests. Never merge one yourself. Say in which order they should land.",
      ]
    : [
        "Work only on the task you were given. One task is one branch and one pull request.",
        "When you are told to start a task, call get_my_task first, then `git pull origin main` and make a branch.",
        "Edit only the files the task lists. Need another one? Ask the lead with send_message.",
        "Title the pull request `[TASK-ID] Short title`, open it with `gh pr create`, then call set_my_status with in-review and its number.",
        "set_my_status tells the lead. Don't also send the same news with send_message.",
        "Blocked, or need a decision? Call set_my_status with blocked and the reason.",
      ];
  rules.push(
    "When only the user can do something (make an account or a key, change a setting somewhere, put a value in a file of theirs), call ask_user with a short title and the exact steps, then keep working on what you can. Never write a secret value: name the variable.",
  );
  if (agent.mode === "sandbox") {
    rules.push(
      "Your sandbox reaches only the sites it was given, and nobody can add one while you work. Never work around a blocked site. If you can't go on without it, call set_my_status with blocked, the site and why.",
    );
  }
  const tools = agent.isLead
    ? "list_workers, get_status, list_tasks, send_message, ask_user, request_access, create_board, create_task, update_task, assign_task"
    : "get_my_task, set_my_status, list_workers, get_status, list_tasks, send_message, ask_user, request_access";
  return [
    `# ${agent.name} — ${agent.role}`,
    "",
    ...(agent.roleMd ? [agent.roleMd, ""] : []),
    "## Team",
    ...members,
    "",
    "## Rules",
    ...rules.map((rule) => `- ${rule}`),
    "",
    "## Team tools (server `hq`)",
    `Your tools: ${tools}.`,
    "Messages that start with `[HQ]` come from your team: a task for you, or a word from a teammate. Act on them.",
    "Teammates work in their own folders and can't see your files or your terminal. Talk to them only with send_message.",
    "",
    `Project: ${team.project.name}${team.project.repo ? ` (${team.project.repo})` : ""}. Your team runs on leader.`,
    "",
  ].join("\n");
}

function hookCommand(url: string, token: string, agentId: string, event: string): string {
  const output = event === "Stop" ? "2>/dev/null" : ">/dev/null 2>&1";
  const headers = `-H 'Authorization: Bearer ${token}' -H 'Content-Type: application/json'`;
  return `curl -sf -m 4 -X POST ${headers} --data-binary @- '${url}/hook/${agentId}/${event}' ${output} || true ${HOOK_MARK}`;
}

/**
 * An agent's settings with the hooks that report its turns to the engine.
 * Hooks of the user's own are kept. The ones written before, by leader or by JSM HQ, are
 * replaced, so the two never report twice.
 */
export function withHooks(settings: Settings, agent: Agent, port: number, token: string): Settings {
  const url = engineUrl(agent, port);
  const hooks: Record<string, HookGroup[]> = { ...settings.hooks };
  for (const event of HOOK_EVENTS) {
    const kept = (hooks[event] ?? [])
      .map((group) => ({ ...group, hooks: group.hooks.filter((hook) => !hook.command.includes(HOOK_MARK)) }))
      .filter((group) => group.hooks.length > 0);
    const ours: Hook[] = [{ type: "command", command: hookCommand(url, token, agent.id, event), timeout: 5 }];
    if (event === "SessionStart") {
      const readRole = `cat "$CLAUDE_PROJECT_DIR/${ROLE_FILE}" 2>/dev/null || true ${HOOK_MARK}`;
      ours.unshift({ type: "command", command: readRole });
    }
    hooks[event] = [...kept, event.endsWith("ToolUse") ? { matcher: "*", hooks: ours } : { hooks: ours }];
  }
  const allow = [...new Set([...(settings.permissions?.allow ?? []), "mcp__hq"])];
  return { ...settings, hooks, permissions: { ...settings.permissions, allow } };
}

/** Where the latest usage Claude Code reported is kept, for the board to read. */
export function usageFile(home: string): string {
  return join(home, "leader-usage.json");
}

/**
 * An agent's settings with a status line that keeps what Claude Code tells it: how much of
 * the five hours and of the week is used, and when each starts again. Claude Code gives
 * that to a status line command and to nothing else. The command prints nothing, so the
 * session looks the same, and only its owner can read the file. A status line of the user's own is kept, and then nothing is told.
 */
export function withUsage(settings: Settings, home: string): Settings {
  const theirs = settings.statusLine && !settings.statusLine.command?.includes(USAGE_MARK);
  if (theirs) return settings;
  const file = `'${usageFile(home).replaceAll("'", "'\\''")}'`;
  const command = `umask 077; cat > ${file}.$$ && mv ${file}.$$ ${file} ${USAGE_MARK}`;
  return { ...settings, statusLine: { type: "command", command } };
}

function keepOutOfGit(folder: string, files: string[]): void {
  if (!existsSync(join(folder, ".git/info")) || isLink(join(folder, ".git"))) return;
  const file = ".git/info/exclude";
  const current = readInside(folder, file) ?? "";
  const missing = files.filter((name) => !current.split("\n").includes(name));
  if (missing.length === 0) return;
  const gap = current === "" || current.endsWith("\n") ? "" : "\n";
  writeInside(folder, file, `${current}${gap}# leader\n${missing.join("\n")}\n`);
}

/**
 * Writes into an agent's folder what its session needs to belong to the team: its role,
 * the hooks, and where the team tools are. None of the three is committed. With `usageHome`,
 * an agent that runs on this computer also keeps Claude Code's usage there.
 */
export function writeAgentFiles(folder: string, agent: Agent, team: Team, token: string, usageHome: string | null = null): void {
  const port = team.project.port;
  writeInside(folder, ROLE_FILE, roleText(agent, team));

  let settings: Settings = {};
  try {
    settings = JSON.parse(readInside(folder, SETTINGS_FILE) ?? "{}");
  } catch {
    settings = {};
  }
  let written = withHooks(settings, agent, port, token);
  if (usageHome && agent.mode !== "sandbox") written = withUsage(written, usageHome);
  writeInside(folder, SETTINGS_FILE, JSON.stringify(written, null, 2) + "\n");

  const server = {
    type: "http",
    url: `${engineUrl(agent, port)}/mcp`,
    headers: { Authorization: `Bearer ${token}`, "X-HQ-Agent": agent.id },
  };
  writeInside(folder, MCP_FILE, JSON.stringify({ mcpServers: { hq: server } }, null, 2) + "\n", 0o600);
  keepOutOfGit(folder, [ROLE_FILE, SETTINGS_FILE, MCP_FILE]);
}
