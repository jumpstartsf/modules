// Reading an audit log that keeps growing. Records can turn up late, so each
// read starts a little before the last one ended and skips what it has seen.
import { createHash } from "node:crypto";

export const FIRST_READ_MS = 7 * 24 * 3600 * 1000;
const short = (id) => createHash("sha256").update(String(id)).digest("base64url").slice(0, 10);

/** Where this read starts. The first one goes back a week, so person search isn't empty. */
export const startOf = (state, now, overlapMs) => (state.cursor ? Math.min(Date.parse(state.cursor), now) - overlapMs : now - FIRST_READ_MS);

/** Drops records seen before; remembers the ones the next read will see again. */
export function unseen(records, state, now, overlapMs, idOf, timeOf) {
  const seen = new Set((state.seen ?? []).map((s) => s.split("@")[1]));
  const fresh = records.filter((r) => !seen.has(short(idOf(r))));
  const newest = Math.max(state.cursor ? Date.parse(state.cursor) : now - overlapMs, ...records.map(timeOf));
  const keepFrom = newest - overlapMs - 60_000;
  const memory = new Map((state.seen ?? []).map((s) => [s.split("@")[1], s]));
  for (const r of records) memory.set(short(idOf(r)), `${Math.floor(timeOf(r) / 1000).toString(36)}@${short(idOf(r))}`);
  return {
    fresh,
    state: { cursor: new Date(newest).toISOString(), seen: [...memory.values()].filter((s) => parseInt(s.split("@")[0], 36) * 1000 >= keepFrom).slice(-10_000) },
  };
}
