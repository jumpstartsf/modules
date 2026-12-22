import { build } from "./app.ts";
import { db, migrate } from "./db.ts";

await migrate();
const app = build();
await app.listen({ host: "0.0.0.0", port: 8080 });

// ECS sends SIGTERM before it stops a task: finish open requests first.
for (const signal of ["SIGTERM", "SIGINT"] as const) {
  process.once(signal, async () => {
    await app.close();
    await db.end();
  });
}
