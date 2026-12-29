import { execFileSync } from "node:child_process";
import { timingSafeEqual } from "node:crypto";
import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { answer } from "./mcp.ts";
import { agentToken } from "./store.ts";
import { readTeam } from "./team.ts";

export type EngineOptions = {
  root: string;
  home: string;
  port: number;
  sessions?: () => Set<string>;
};

const BODY_LIMIT = 1024 * 1024;
const PARSE_ERROR = { jsonrpc: "2.0", id: null, error: { code: -32700, message: "Not JSON." } };

/** The tmux sessions that exist right now. */
export function tmuxSessions(): Set<string> {
  try {
    const out = execFileSync("tmux", ["list-sessions", "-F", "#{session_name}"], { encoding: "utf8", stdio: "pipe" });
    return new Set(out.split("\n").filter(Boolean));
  } catch {
    return new Set();
  }
}

function sameSecret(given: string, expected: string): boolean {
  const a = Buffer.from(given);
  const b = Buffer.from(expected);
  return a.length === b.length && timingSafeEqual(a, b);
}

function readBody(request: IncomingMessage): Promise<string> {
  return new Promise((resolve, reject) => {
    const chunks: Buffer[] = [];
    let size = 0;
    request.on("data", (chunk: Buffer) => {
      size += chunk.length;
      if (size > BODY_LIMIT) reject(new Error("too large"));
      else chunks.push(chunk);
    });
    request.on("end", () => resolve(Buffer.concat(chunks).toString("utf8")));
    request.on("error", reject);
  });
}

function send(response: ServerResponse, status: number, body?: unknown): void {
  if (body === undefined) {
    response.writeHead(status).end();
    return;
  }
  response.writeHead(status, { "Content-Type": "application/json" }).end(JSON.stringify(body));
}

/**
 * Serves the team tools of one project on this computer only.
 * An agent presents the project's token and its own id; the team and the plan are read
 * again for every call, so nothing is lost when the engine restarts.
 */
export function startEngine(options: EngineOptions): Promise<Server> {
  const token = agentToken(options.home);
  const sessions = options.sessions ?? tmuxSessions;

  const server = createServer(async (request, response) => {
    try {
      const path = new URL(request.url ?? "/", "http://127.0.0.1").pathname;
      if (path !== "/mcp") return send(response, 404);
      const team = readTeam(options.root);
      const me = team.agents.find((agent) => agent.id === request.headers["x-hq-agent"]);
      if (!me || !sameSecret(request.headers.authorization ?? "", `Bearer ${token}`)) return send(response, 401);
      if (request.method !== "POST") return send(response, 405);

      let message: unknown;
      try {
        message = JSON.parse(await readBody(request));
      } catch {
        return send(response, 400, PARSE_ERROR);
      }
      const reply = answer({ root: options.root, team, me, sessions }, message);
      return reply ? send(response, 200, reply) : send(response, 202);
    } catch {
      return send(response, 500);
    }
  });

  return new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(options.port, "127.0.0.1", () => resolve(server));
  });
}
