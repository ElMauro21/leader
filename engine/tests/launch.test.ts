import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readFileSync, statSync, symlinkSync, writeFileSync } from "node:fs";
import { createServer } from "node:net";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, test } from "node:test";
import { down, resumeArgs, servedByAnother, up, type Launch } from "../src/launch.ts";
import type { Sbx } from "../src/sbx.ts";
import { readTeam } from "../src/team.ts";
import { realTmux } from "../src/tmux.ts";
import { copyDemo, emptyHome, fakeTmux } from "./helpers.ts";

type Changes = Record<string, Record<string, unknown>>;

function project(changes: Changes = {}): string {
  const root = copyDemo();
  const file = join(root, ".jsmhq/config.json");
  const config = JSON.parse(readFileSync(file, "utf8"));
  config.project.repo = "demo";
  for (const agent of config.team) Object.assign(agent, changes[agent.id]);
  writeFileSync(file, JSON.stringify(config));
  return root;
}

function fakeSbx(existing: string[] = [], reachable = true) {
  const calls: string[] = [];
  const given: Record<string, string[]> = {};
  const sbx: Sbx = {
    exists: (name) => existing.includes(name),
    reaches: () => reachable,
    given: (name) => new Set(given[name] ?? []),
    allow: (host, name) => {
      calls.push(`allow ${host}${name ? ` for ${name}` : ""}`);
      return host.startsWith("refused") ? "sbx says no" : null;
    },
    stop: (name) => void calls.push(`stop ${name}`),
  };
  return { sbx, calls, given };
}

function setup(changes: Changes = {}, running: Record<string, number> = {}, lastScreens: Record<string, string> = {}) {
  const root = project(changes);
  const home = emptyHome();
  for (const agent of ["mauro", "nana", "camilin"]) mkdirSync(join(home, agent, ".git/info"), { recursive: true });
  const tmux = fakeTmux(running, lastScreens);
  const { sbx, calls, given } = fakeSbx(["hq-demo-nana"]);
  let asked = 0;
  const launch: Launch = {
    root,
    home,
    tmux,
    sbx,
    engine: ["node", "main.ts"],
    portAnswers: async () => asked++ > 0,
    settleMs: 0,
    sandboxWaitMs: 0,
  };
  return { root, home, tmux, sbx, calls, given, launch };
}

const results = (outcomes: { who: string; result: string }[]) => outcomes.map(({ who, result }) => `${who} ${result}`);

test("the whole team wakes: the engine first, then each agent in its place", async () => {
  const { root, home, tmux, launch } = setup({
    nana: { model: "opus", sandbox: { resources: { cpus: 2, memoryGb: 1.5 }, allow: [] } },
    camilin: { sandbox: { resources: { cpus: 3, memoryGb: 2 }, allow: [] } },
  });
  assert.deepEqual(results(await up(launch)), ["engine started", "Mauro started", "Nana started", "Camilin started"]);
  assert.deepEqual(tmux.started, [
    { session: "leader-demo-engine", folder: root, program: ["node", "main.ts", root] },
    { session: "hq-demo-mauro", folder: join(home, "mauro"), program: ["claude", "--mcp-config", ".claude/hq-mcp.json"] },
    {
      session: "hq-demo-nana",
      folder: join(home, "nana"),
      program: ["sbx", "run", "--name", "hq-demo-nana", "-e", "BROWSER=/usr/local/bin/xdg-open", "claude", join(home, "nana"), "--", "--mcp-config", ".claude/hq-mcp.json", "--model", "opus"],
    },
    {
      session: "hq-demo-camilin",
      folder: join(home, "camilin"),
      program: ["sbx", "run", "--name", "hq-demo-camilin", "--cpus", "3", "--memory", "2048m", "-e", "BROWSER=/usr/local/bin/xdg-open", "claude", join(home, "camilin"), "--", "--mcp-config", ".claude/hq-mcp.json"],
    },
  ]);
});

test("what already runs is left alone", async () => {
  const { tmux, launch } = setup({}, { "leader-demo-engine": 5, "hq-demo-mauro": 5, "leader-demo-nana": 5 });
  assert.deepEqual(results(await up(launch)), ["engine running", "Mauro running", "Nana running", "Camilin started"]);
  assert.deepEqual(tmux.started.map((start) => start.session), ["hq-demo-camilin"]);
});

const LAST_SCREEN = [
  "Resume this session with:",
  "claude --mcp-config .claude/hq-mcp.json --resume 0e8798e7-9d4d-4c71-9d3f-b1cbf0b2cafc",
  "Pane is dead (status 0, Tue Dec 29 11:36:13 2026)",
].join("\n");

test("an agent whose program ended is started again and goes on with its conversation", async () => {
  const running = { "leader-demo-engine": 1, "hq-demo-mauro": 300, "hq-demo-nana": 2, "hq-demo-camilin": 900 };
  const { home, tmux, launch } = setup({}, running, { "hq-demo-mauro": LAST_SCREEN, "hq-demo-camilin": "Pane is dead (status 1)" });
  const outcomes = await up(launch);
  assert.deepEqual(results(outcomes), ["engine running", "Mauro started", "Nana running", "Camilin started"]);
  assert.deepEqual(tmux.killed.sort(), ["hq-demo-camilin", "hq-demo-mauro"]);
  assert.deepEqual(tmux.started[0], {
    session: "hq-demo-mauro",
    folder: join(home, "mauro"),
    program: ["claude", "--mcp-config", ".claude/hq-mcp.json", "--resume", "0e8798e7-9d4d-4c71-9d3f-b1cbf0b2cafc"],
  });
  assert.deepEqual(tmux.started[1].program.slice(-4), ["--", "--mcp-config", ".claude/hq-mcp.json", "--continue"]);
  assert.match(outcomes[1].detail ?? "", /goes on with the same conversation/);
  assert.equal(outcomes[2].detail, undefined);
});

test("a conversation is resumed by the id its last screen names, or else the latest one", () => {
  assert.deepEqual(resumeArgs(LAST_SCREEN), ["--resume", "0e8798e7-9d4d-4c71-9d3f-b1cbf0b2cafc"]);
  assert.deepEqual(resumeArgs("Pane is dead (status 0)"), ["--continue"]);
  assert.deepEqual(resumeArgs("claude --resume not-an-id; rm -rf x"), ["--continue"]);
  assert.deepEqual(resumeArgs(""), ["--continue"]);
});

test("JSM HQ serves a project when its port answers and leader's engine is not up", async () => {
  const team = readTeam(project());
  const yes = async () => true;
  const no = async () => false;
  assert.equal(await servedByAnother(team, fakeTmux({}), yes), true);
  assert.equal(await servedByAnother(team, fakeTmux({}), no), false);
  assert.equal(await servedByAnother(team, fakeTmux({ "leader-demo-engine": 5 }), yes), false);
});

test("while JSM HQ serves the project, nothing is started and nothing is written", async () => {
  const { home, tmux, launch } = setup();
  launch.portAnswers = async () => true;
  const outcomes = await up(launch);
  assert.deepEqual(results(outcomes), ["engine left"]);
  assert.match(outcomes[0].detail ?? "", /port 7420 already answers/);
  assert.deepEqual(tmux.started, []);
  assert.equal(existsSync(join(home, "mauro/.jsmhq-role.md")), false);
});

test("an engine that does not come up stops the rest", async () => {
  const { tmux, launch } = setup();
  launch.portAnswers = async () => false;
  tmux.screen = () => "Error: port 7420 is taken";
  tmux.start = (session) => tmux.started.push({ session, folder: "", program: [] }) < 0;
  assert.deepEqual(results(await up(launch)), ["engine failed"]);
  assert.equal(tmux.started.length, 1);
});

test("each agent's folder gets its role, its hooks and the way to the tools", async () => {
  const { home, launch } = setup({ nana: { roleMd: "You own the server.\n" } });
  const mine = { hooks: [{ type: "command", command: "echo mine" }] };
  const old = { hooks: [{ type: "command", command: "curl old-address # jsmhq-hook" }] };
  mkdirSync(join(home, "nana/.claude"));
  writeFileSync(join(home, "nana/.claude/settings.local.json"), JSON.stringify({ env: { A: "1" }, hooks: { Stop: [mine, old] }, permissions: { allow: ["Bash(ls)"] } }));
  await up(launch);
  const token = readFileSync(join(home, "agent-token"), "utf8").trim();

  const role = readFileSync(join(home, "nana/.jsmhq-role.md"), "utf8");
  assert.match(role, /^# Nana — Server and Rules Developer\n\nYou own the server\.\n\n## Team\n- Mauro — Lead \(lead\)\n- Nana — Server and Rules Developer ← you\n/);
  assert.match(role, /Your tools: get_my_task, set_my_status, list_workers, get_status, list_tasks, send_message, ask_user, request_access\./);
  assert.match(role, /call ask_user with a short title and the exact steps/);
  assert.match(role, /nobody can add one while you work/);
  const leadRole = readFileSync(join(home, "mauro/.jsmhq-role.md"), "utf8");
  assert.match(leadRole, /Your tools: list_workers, get_status, list_tasks, send_message, ask_user, request_access, create_board/);
  assert.doesNotMatch(leadRole, /sandbox/);

  const settings = JSON.parse(readFileSync(join(home, "nana/.claude/settings.local.json"), "utf8"));
  assert.deepEqual(settings.env, { A: "1" });
  assert.deepEqual(settings.permissions.allow, ["Bash(ls)", "mcp__hq"]);
  assert.deepEqual(Object.keys(settings.hooks), ["Stop", "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "Notification", "SessionEnd"]);
  assert.deepEqual(settings.hooks.Stop, [
    mine,
    { hooks: [{ type: "command", timeout: 5, command: `curl -sf -m 4 -X POST -H 'Authorization: Bearer ${token}' -H 'Content-Type: application/json' --data-binary @- 'http://host.docker.internal:7420/hook/nana/Stop' 2>/dev/null || true # jsmhq-hook` }] },
  ]);
  assert.equal(settings.hooks.PreToolUse[0].matcher, "*");
  assert.match(settings.hooks.PreToolUse[0].hooks[0].command, /\/hook\/nana\/PreToolUse' >\/dev\/null 2>&1 \|\| true # jsmhq-hook$/);
  assert.equal(settings.hooks.SessionStart[0].hooks[0].command, 'cat "$CLAUDE_PROJECT_DIR/.jsmhq-role.md" 2>/dev/null || true # jsmhq-hook');

  const mcpFile = join(home, "mauro/.claude/hq-mcp.json");
  assert.equal(statSync(mcpFile).mode & 0o777, 0o600);
  assert.deepEqual(JSON.parse(readFileSync(mcpFile, "utf8")), {
    mcpServers: { hq: { type: "http", url: "http://127.0.0.1:7420/mcp", headers: { Authorization: `Bearer ${token}`, "X-HQ-Agent": "mauro" } } },
  });
  assert.equal(readFileSync(join(home, "nana/.git/info/exclude"), "utf8"), "# leader\n.jsmhq-role.md\n.claude/settings.local.json\n.claude/hq-mcp.json\n");

  await up({ ...launch, tmux: fakeTmux() });
  const again = JSON.parse(readFileSync(join(home, "nana/.claude/settings.local.json"), "utf8"));
  assert.deepEqual(again, settings);
  assert.equal(readFileSync(join(home, "nana/.git/info/exclude"), "utf8").split("\n").length, 5);
});

test("a link planted in an agent's folder is never written through", async () => {
  const { home, launch } = setup();
  const outside = mkdtempSync(join(tmpdir(), "leader-outside-"));
  symlinkSync(outside, join(home, "nana/.claude"));
  writeFileSync(join(outside, "keep.txt"), "mine");
  symlinkSync(join(outside, "keep.txt"), join(home, "camilin/.jsmhq-role.md"));
  const outcomes = await up(launch);
  assert.deepEqual(results(outcomes), ["engine started", "Mauro started", "Nana failed", "Camilin started"]);
  assert.match(outcomes[2].detail ?? "", /is a link\. Remove it and start again\./);
  assert.equal(readFileSync(join(outside, "keep.txt"), "utf8"), "mine");
  assert.equal(existsSync(join(outside, "settings.local.json")), false);
  assert.match(readFileSync(join(home, "camilin/.jsmhq-role.md"), "utf8"), /^# Camilin/);
});

test("sandboxes are let to call the engine, and each gets only the sites it lacks", async () => {
  const { launch, calls, given, sbx } = setup({ nana: { sandbox: { allow: ["github.com", "zod.dev", "refused.example"] } } });
  sbx.reaches = () => false;
  given["hq-demo-nana"] = ["github.com"];
  const outcomes = await up(launch);
  assert.deepEqual(calls.filter((call) => call.includes("7420")).slice(0, 2), ["allow localhost:7420", "allow host.docker.internal:7420"]);
  assert.deepEqual(calls.filter((call) => call.includes("for")), ["allow zod.dev for hq-demo-nana", "allow refused.example for hq-demo-nana"]);
  assert.deepEqual(outcomes[2], { who: "Nana", result: "started", detail: "some sites were not given: sbx says no" });
});

test("an agent that cannot start says why, and the others go on", async () => {
  const { launch, sbx, tmux } = setup({ mauro: { cli: "codex" }, camilin: { workspacePath: "/nonexistent/camilin" } });
  sbx.exists = () => null;
  const outcomes = await up(launch);
  assert.deepEqual(results(outcomes), ["engine started", "Mauro failed", "Nana failed", "Camilin failed"]);
  assert.match(outcomes[1].detail ?? "", /Claude Code only/);
  assert.match(outcomes[2].detail ?? "", /sbx did not answer/);
  assert.match(outcomes[3].detail ?? "", /Folder not found: \/nonexistent\/camilin/);
  assert.equal(tmux.started.length, 1);
});

test("a session that dies at once is reported with the command to try", async () => {
  const { launch, tmux } = setup();
  const start = tmux.start;
  tmux.start = (session, folder, program) => {
    const started = start(session, folder, program);
    if (!session.endsWith("engine")) tmux.kill(session);
    return started;
  };
  const outcomes = await up(launch);
  assert.equal(outcomes[1].result, "failed");
  assert.match(outcomes[1].detail ?? "", /stopped at once.*cd .*mauro && claude --mcp-config/);
});

test("a session whose program ends at once is reported too, and its last screen is not left behind", async () => {
  const { launch, tmux } = setup();
  const start = tmux.start;
  tmux.start = (session, folder, program) => {
    const started = start(session, folder, program);
    if (!session.endsWith("engine")) tmux.end(session);
    return started;
  };
  const outcomes = await up(launch);
  assert.deepEqual(results(outcomes), ["engine started", "Mauro failed", "Nana failed", "Camilin failed"]);
  assert.match(outcomes[1].detail ?? "", /stopped at once/);
  assert.deepEqual([...tmux.sessions().keys()], ["leader-demo-engine"]);
});

test("an engine whose program ended is started again", async () => {
  const running = { "leader-demo-engine": 400, "hq-demo-mauro": 1, "hq-demo-nana": 1, "hq-demo-camilin": 1 };
  const { root, tmux, launch } = setup({}, running, { "leader-demo-engine": "Error: it crashed" });
  assert.deepEqual(results(await up(launch)), ["engine started", "Mauro running", "Nana running", "Camilin running"]);
  assert.deepEqual(tmux.killed, ["leader-demo-engine"]);
  assert.deepEqual(tmux.started, [{ session: "leader-demo-engine", folder: root, program: ["node", "main.ts", root] }]);
});

test("an agent on this computer keeps Claude Code's usage for the board, and one in a sandbox does not", async () => {
  const { home, launch } = setup();
  await up(launch);
  const settings = (id: string) => JSON.parse(readFileSync(join(home, id, ".claude/settings.local.json"), "utf8"));
  const line = settings("mauro").statusLine;
  assert.equal(line.type, "command");
  assert.match(line.command, /^umask 077; cat > '.*leader-usage\.json'\.\$\$ && mv '.*leader-usage\.json'\.\$\$ '.*leader-usage\.json' # leader-usage$/);
  assert.ok(line.command.includes(home));
  assert.equal(settings("nana").statusLine, undefined);
  execFileSync("sh", ["-c", line.command], { input: '{"rate_limits":{}}' });
  assert.equal(statSync(join(home, "leader-usage.json")).mode & 0o777, 0o600);
  assert.equal(readFileSync(join(home, "leader-usage.json"), "utf8"), '{"rate_limits":{}}');
});

test("a status line of the user's own is kept, in the agent's folder or in their own settings", async () => {
  const first = setup();
  mkdirSync(join(first.home, "mauro/.claude"), { recursive: true });
  writeFileSync(join(first.home, "mauro/.claude/settings.local.json"), JSON.stringify({ statusLine: { type: "command", command: "mine" } }));
  await up(first.launch);
  assert.equal(JSON.parse(readFileSync(join(first.home, "mauro/.claude/settings.local.json"), "utf8")).statusLine.command, "mine");

  const second = setup();
  second.launch.ownStatusLine = true;
  await up(second.launch);
  assert.equal(JSON.parse(readFileSync(join(second.home, "mauro/.claude/settings.local.json"), "utf8")).statusLine, undefined);
});

test("the team goes home: sessions end, sandboxes stop, the engine ends", () => {
  const { launch, tmux, calls } = setup({}, { "leader-demo-engine": 5, "hq-demo-mauro": 5, "hq-demo-nana": 5, "hq-other-nana": 5 });
  assert.deepEqual(results(down(launch)), ["Mauro stopped", "Nana stopped", "Camilin off", "engine stopped"]);
  assert.deepEqual(tmux.killed, ["hq-demo-mauro", "hq-demo-nana", "leader-demo-engine"]);
  assert.deepEqual(calls, ["stop hq-demo-nana"]);
  assert.deepEqual(results(down(launch)), ["Mauro off", "Nana off", "Camilin off", "engine off"]);
});

test("for real: tmux sessions, a cloned folder and an engine that answers", async () => {
  const root = project({ nana: { mode: "local" }, camilin: { mode: "local" } });
  const git = (...args: string[]) => execFileSync("git", ["-c", "user.name=t", "-c", "user.email=t@example.com", ...args], { cwd: root, stdio: "pipe" });
  git("init", "-q", "-b", "main");
  git("add", "-A");
  git("commit", "-q", "-m", "init");
  const home = emptyHome();
  const bin = mkdtempSync(join(tmpdir(), "leader-bin-"));
  writeFileSync(join(bin, "claude"), '#!/bin/sh\necho "claude $*"\nexec cat\n', { mode: 0o755 });
  const command = ["tmux", "-S", join(bin, "sock"), "-f", "/dev/null"];
  const tmux = realTmux(command);
  after(() => {
    try {
      execFileSync(command[0], [...command.slice(1), "kill-server"], { stdio: "pipe" });
    } catch {
      return;
    }
  });
  const port = await new Promise<number>((resolve) => {
    const probe = createServer().listen(0, "127.0.0.1", () => {
      const { port: free } = probe.address() as { port: number };
      probe.close(() => resolve(free));
    });
  });
  const main = join(import.meta.dirname, "../src/main.ts");
  const launch: Launch = {
    root,
    home,
    tmux,
    sbx: fakeSbx().sbx,
    engine: [process.execPath, main, "--port", String(port), "--home", home],
    claude: join(bin, "claude"),
    portAnswers: undefined,
    settleMs: 300,
  };
  const config = JSON.parse(readFileSync(join(root, ".jsmhq/config.json"), "utf8"));
  config.project.hqPort = port;
  writeFileSync(join(root, ".jsmhq/config.json"), JSON.stringify(config));

  assert.deepEqual(results(await up(launch)), ["engine started", "Mauro started", "Nana started", "Camilin started"]);
  assert.deepEqual([...tmux.sessions().keys()].sort(), ["hq-demo-camilin", "hq-demo-mauro", "hq-demo-nana", "leader-demo-engine"]);
  assert.equal(tmux.screen("hq-demo-nana"), "claude --mcp-config .claude/hq-mcp.json");
  assert.equal(existsSync(join(home, "nana/tests/fixtures")) || existsSync(join(home, "nana/.jsmhq/plan.json")), true);
  assert.equal((await fetch(`http://127.0.0.1:${port}/mcp`, { method: "POST", body: "{}" })).status, 401);
  assert.match(readFileSync(join(home, "nana/.claude/hq-mcp.json"), "utf8"), new RegExp(`127\\.0\\.0\\.1:${port}/mcp`));

  assert.deepEqual(results(await up(launch)), ["engine running", "Mauro running", "Nana running", "Camilin running"]);
  assert.deepEqual(results(down(launch)), ["Mauro stopped", "Nana stopped", "Camilin stopped", "engine stopped"]);
  assert.deepEqual([...tmux.sessions().keys()], []);
});
