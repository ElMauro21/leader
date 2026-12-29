import { callTool, toolsFor, type Context } from "./tools.ts";

export type Reply = {
  jsonrpc: "2.0";
  id: string | number | null;
  result?: unknown;
  error?: { code: number; message: string };
};

const VERSIONS = ["2025-06-18", "2025-03-26", "2024-11-05"];

const UNKNOWN_METHOD = -32601;
const BAD_PARAMS = -32602;
const BAD_REQUEST = -32600;

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function result(context: Context, method: string, params: Record<string, unknown>): unknown {
  if (method === "initialize") {
    const asked = String(params.protocolVersion ?? "");
    return {
      protocolVersion: VERSIONS.includes(asked) ? asked : VERSIONS[0],
      capabilities: { tools: {} },
      serverInfo: { name: "leader", version: "0.1.0" },
    };
  }
  if (method === "ping") return {};
  if (method === "tools/list") return { tools: toolsFor(context.me) };
  if (method === "tools/call") {
    if (typeof params.name !== "string") return undefined;
    const input = isRecord(params.arguments) ? params.arguments : {};
    const { text, isError } = callTool(context, params.name, input);
    return { content: [{ type: "text", text }], ...(isError ? { isError } : {}) };
  }
  return null;
}

/**
 * Answers one message of the Model Context Protocol, the way agents ask for tools.
 * A notice, which carries no id, gets no answer.
 */
export function answer(context: Context, message: unknown): Reply | null {
  if (!isRecord(message) || typeof message.method !== "string") {
    return { jsonrpc: "2.0", id: null, error: { code: BAD_REQUEST, message: "Not a request." } };
  }
  const id = message.id;
  if (typeof id !== "string" && typeof id !== "number") return null;
  const found = result(context, message.method, isRecord(message.params) ? message.params : {});
  if (found === null) {
    return { jsonrpc: "2.0", id, error: { code: UNKNOWN_METHOD, message: `No method ${message.method}.` } };
  }
  if (found === undefined) {
    return { jsonrpc: "2.0", id, error: { code: BAD_PARAMS, message: "tools/call needs the name of a tool." } };
  }
  return { jsonrpc: "2.0", id, result: found };
}
