import { timingSafeEqual } from "node:crypto";
import { createServer, type IncomingMessage, type Server, type ServerResponse } from "node:http";
import { deliver } from "./deliver.ts";
import { answer } from "./mcp.ts";
import { agentToken } from "./store.ts";
import { readTeam } from "./team.ts";
import { realTmux, type Tmux } from "./tmux.ts";
import { answerHook } from "./turns.ts";

export type EngineOptions = {
  root: string;
  home: string;
  port: number;
  tmux?: Tmux;
  /** How often waiting messages are tried again. */
  deliverEveryMs?: number;
  quietSeconds?: number;
  submitWaitMs?: number;
};

const BODY_LIMIT = 1024 * 1024;
const PARSE_ERROR = { jsonrpc: "2.0", id: null, error: { code: -32700, message: "Not JSON." } };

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

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

/**
 * Serves one project on this computer only: the team tools at /mcp, and the hooks of the
 * agents' sessions at /hook/<agent>/<event>. Every caller presents the project's token.
 * The team, the plan and the messages are read from disk for every call, so nothing is lost
 * when the engine restarts.
 */
export function startEngine(options: EngineOptions): Promise<Server> {
  const { root, home } = options;
  const token = agentToken(home);
  const tmux = options.tmux ?? realTmux();
  const sessions = () => tmux.sessions();
  const deliverNow = () =>
    void deliver({
      home,
      team: readTeam(root),
      tmux,
      quietSeconds: options.quietSeconds,
      submitWaitMs: options.submitWaitMs,
    }).catch(() => {});

  const server = createServer(async (request, response) => {
    try {
      const [, area, agentId, event] = new URL(request.url ?? "/", "http://127.0.0.1").pathname.split("/");
      if (area !== "mcp" && area !== "hook") return send(response, 404);
      if (!sameSecret(request.headers.authorization ?? "", `Bearer ${token}`)) return send(response, 401);
      const team = readTeam(root);

      let message: unknown;
      const read = async (whenEmpty?: string) => {
        message = JSON.parse((await readBody(request)) || whenEmpty || "");
      };

      if (area === "hook") {
        if (request.method !== "POST") return send(response, 405);
        try {
          await read("{}");
        } catch {
          return send(response, 400);
        }
        const body = isRecord(message) ? message : {};
        const found = answerHook(home, team, decodeURIComponent(agentId ?? ""), event ?? "", body);
        return send(response, found.status, found.body);
      }

      const me = team.agents.find((agent) => agent.id === request.headers["x-hq-agent"]);
      if (!me) return send(response, 401);
      if (request.method !== "POST") return send(response, 405);
      try {
        await read();
      } catch {
        return send(response, 400, PARSE_ERROR);
      }
      const reply = answer({ root, home, team, me, sessions }, message);
      deliverNow();
      return reply ? send(response, 200, reply) : send(response, 202);
    } catch {
      return send(response, 500);
    }
  });

  const timer = setInterval(deliverNow, options.deliverEveryMs ?? 2000);
  server.on("close", () => clearInterval(timer));

  return new Promise((resolve, reject) => {
    server.once("error", reject);
    server.listen(options.port, "127.0.0.1", () => resolve(server));
  });
}
