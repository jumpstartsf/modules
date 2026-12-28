// Between Node's requests and the web's Request and Response.
import type { IncomingMessage, ServerResponse } from "node:http";

export type AnyRequest = { method?: string; headers: Headers | IncomingMessage["headers"] };

export function header(req: AnyRequest, name: string): string | null {
  if (typeof (req.headers as Headers).get === "function") return (req.headers as Headers).get(name);
  const v = (req.headers as IncomingMessage["headers"])[name];
  return Array.isArray(v) ? v.join(", ") : (v ?? null);
}

const MAX_BODY = 10_000;

/** Express's own `url` loses the part the app was mounted on. */
export const pathOf = (req: IncomingMessage & { originalUrl?: string }) => req.originalUrl ?? req.url ?? "/";

async function readBody(req: IncomingMessage): Promise<string | null> {
  let body = "";
  req.setEncoding("utf8");
  for await (const chunk of req) {
    body += chunk;
    if (body.length > MAX_BODY) return null;
  }
  return body;
}

/** Answers with a web handler, on Node's own server, Express or Fastify. Never throws: a rejection could stop the whole app. */
export async function answer(handler: (req: Request) => Promise<Response>, origin: string, req: IncomingMessage, res: ServerResponse): Promise<void> {
  try {
    // A rate limit or a rule in front of the app reads the path as it was sent. So must this:
    // new URL() would turn /auth/./email into /auth/email.
    const path = pathOf(req).split("?")[0]!;
    if (new URL(origin + path).pathname !== path) return void res.writeHead(404).end();
    const headers = new Headers();
    for (const [name, value] of Object.entries(req.headers)) if (value !== undefined) headers.set(name, String(value));
    const body = req.method === "POST" ? await readBody(req) : undefined;
    if (body === null) return void res.writeHead(413, { connection: "close" }).end();
    // Only the path comes from the request. The host is yours, whatever the Host header says.
    const out = await handler(new Request(origin + pathOf(req), { method: req.method ?? "GET", headers, ...(body === undefined ? {} : { body }) }));
    res.statusCode = out.status;
    for (const [name, value] of out.headers) if (name !== "set-cookie") res.setHeader(name, value);
    const cookies = out.headers.getSetCookie();
    if (cookies.length) res.setHeader("set-cookie", cookies);
    res.end(await out.text());
  } catch {
    // The browser hung up, or sent something that isn't a request.
    if (res.headersSent) res.destroy();
    else res.writeHead(400, { connection: "close" }).end();
  }
}
