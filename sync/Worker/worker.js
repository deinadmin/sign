// The mailbox for sync. The Mac app puts it into the Cloudflare account of its user (see docs/pairing.md).
// It only stores sealed data and cannot read any of it.
//
//   GET    /<box>   the content, 204 if there is none, 304 if it is still the one in If-None-Match
//   PUT    /<box>   replaces the content named in If-Match ("none" for no content), else 412
//   DELETE /<box>   removes the content for good. After that every request gets 410
//
// The token of a box is a signature of its name, so nobody else can reach or create one.
import { DurableObject } from "cloudflare:workers";

const LIMIT = 24 * 1024 * 1024;
const PART = 1024 * 1024;  // a row holds at most 2 MB
const DAY = 24 * 60 * 60 * 1000;

const bytes = hex => Uint8Array.from(hex.match(/../g), pair => parseInt(pair, 16));

async function isAllowed(request, box, env) {
  const token = /^Bearer ([0-9a-f]{64})$/.exec(request.headers.get("Authorization") ?? "")?.[1];
  if (!token) return false;
  const key = await crypto.subtle.importKey("raw", bytes(env.ADMIN), { name: "HMAC", hash: "SHA-256" }, false, ["verify"]);
  return crypto.subtle.verify("HMAC", key, bytes(token), new TextEncoder().encode(box));
}

export default {
  async fetch(request, env) {
    const path = new URL(request.url).pathname;
    if (path === "/") return new Response("sign-sync 1");
    const box = /^\/([0-9a-f]{32})$/.exec(path)?.[1];
    if (!box || !(await isAllowed(request, box, env))) return new Response("Not found", { status: 404 });
    if (Number(request.headers.get("Content-Length") ?? 0) > LIMIT) return new Response("Too large", { status: 413 });
    return env.BOX.get(env.BOX.idFromName(box)).fetch(request);
  },
};

export class Box extends DurableObject {
  constructor(state, env) {
    super(state, env);
    this.sql = state.storage.sql;
    this.prepare();
  }

  prepare() {
    this.sql.exec("CREATE TABLE IF NOT EXISTS part (n INTEGER PRIMARY KEY, data BLOB NOT NULL)");
    this.sql.exec("CREATE TABLE IF NOT EXISTS note (name TEXT PRIMARY KEY, value TEXT NOT NULL)");
  }

  note(name) {
    return this.sql.exec("SELECT value FROM note WHERE name = ?", name).toArray()[0]?.value;
  }

  write(name, value) {
    this.sql.exec("INSERT OR REPLACE INTO note VALUES (?, ?)", name, String(value));
  }

  async fetch(request) {
    if (this.note("closed")) return new Response("Gone", { status: 410 });
    const now = Date.now();
    const role = request.headers.get("Sign-Role") === "mac" ? "mac" : "phone";
    const other = role === "mac" ? "phone" : "mac";
    if (now - Number(this.note(role) ?? 0) > 30_000) {
      this.write(role, now);
      await this.ctx.storage.setAlarm(now + 180 * DAY);
    }
    const headers = { "Cache-Control": "no-store" };
    if (this.note(other)) headers["Sign-Seen"] = this.note(other);  // when the other device last looked
    const reply = (status, body = null) => new Response(body, { status, headers });
    const version = this.note("version");
    if (version) headers.ETag = version;

    if (request.method === "GET") {
      if (!version) return reply(204);
      if (request.headers.get("If-None-Match") === version) return reply(304);
      const parts = this.sql.exec("SELECT data FROM part ORDER BY n").toArray().map(row => row.data);
      headers["Content-Type"] = "application/octet-stream";
      return reply(200, await new Blob(parts).arrayBuffer());
    }
    if (request.method === "PUT") {
      const body = await request.arrayBuffer();
      if (body.byteLength > LIMIT) return reply(413);
      if (!body.byteLength) return reply(400);
      // Read again: another device may have written while the body came in.
      if (request.headers.get("If-Match") !== (this.note("version") ?? "none")) return reply(412);
      headers.ETag = `"${crypto.randomUUID()}"`;
      this.ctx.storage.transactionSync(() => {
        this.sql.exec("DELETE FROM part");
        for (let n = 0; n * PART < body.byteLength; n++) {
          this.sql.exec("INSERT INTO part VALUES (?, ?)", n, body.slice(n * PART, (n + 1) * PART));
        }
        this.write("version", headers.ETag);
      });
      return reply(200);
    }
    if (request.method === "DELETE") {
      this.ctx.storage.transactionSync(() => {
        this.sql.exec("DELETE FROM part");
        this.sql.exec("DELETE FROM note");
        this.write("closed", now);
      });
      await this.ctx.storage.deleteAlarm();
      return new Response(null, { status: 200 });
    }
    return reply(405);
  }

  // Nobody looked for half a year. The devices still have everything and fill the box again if they come back.
  async alarm() {
    await this.ctx.storage.deleteAll();
    this.prepare();
  }
}
