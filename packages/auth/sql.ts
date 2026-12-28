// Writes the tables as SQL files too (dist/sql), one for each step, for apps
// that run their migrations before a deploy, such as a Worker with D1.
import { mkdirSync, writeFileSync } from "node:fs";
import { MIGRATIONS } from "./src/store.ts";

const folder = new URL("dist/sql/", import.meta.url);
mkdirSync(folder, { recursive: true });
for (const [i, step] of MIGRATIONS.entries()) {
  const all = [
    ...(i ? [] : ["CREATE TABLE auth_versions (version INTEGER PRIMARY KEY)"]), // what auth.migrate() goes by
    ...step, `INSERT INTO auth_versions (version) VALUES (${i + 1})`,
  ];
  writeFileSync(new URL(`auth_${i + 1}.sql`, folder), `-- From @jumpstartsf/auth, step ${i + 1}.\n${all.map((s) => `${s};\n`).join("")}`);
}
