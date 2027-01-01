// ============================================================
// Production start
// ============================================================
// Migrate, rebuild the public demo, score the diagnosis benchmark,
// then serve. build.mjs compiles this into dist/start.mjs, and
// scripts/start-production.mjs runs it once the configuration has
// been checked.
//
// The hosted app sleeps when nobody is using it, so all of this
// happens with a visitor waiting. It is one compiled process for
// that reason: on half a core, starting Node and its TypeScript
// loader again for each step took longer than the steps did.
//
// The demo is rebuilt on every start deliberately. The hosted
// deployment is the link people follow, and an empty workspace
// behind it is worse than no link at all, so the data the demo
// needs is part of starting up, not a manual step someone has to
// remember after every deploy. It is idempotent and scoped to the
// demo repository id, so it never touches a connected repository.
// ============================================================

import type { ServerType } from '@hono/node-server';
import { migrate } from '@codelens/db/migrations';
import { seedPipelineDemo } from '@codelens/db/seed-pipeline';
import { runBenchmark } from './pipeline/benchmark';

let server: ServerType | undefined;

// As process 1 in a container, Node only stops for a signal it handles.
// Requests under way get a few seconds to finish.
for (const signal of ['SIGINT', 'SIGTERM'] as const)
  process.once(signal, () => {
    if (!server) process.exit(0);
    server.close(() => process.exit(0));
    setTimeout(() => process.exit(0), 5_000).unref();
  });

const timings: string[] = [];
async function timed<T>(label: string, step: () => Promise<T>): Promise<T> {
  const started = performance.now();
  try {
    return await step();
  } finally {
    timings.push(`${label} ${Math.round(performance.now() - started)} ms`);
  }
}

/**
 * Steps that make the demo work but are not required to serve real
 * traffic. A failure here is logged and the server still starts --
 * a broken demo should not take down a workspace someone is using.
 */
async function prepareDemo() {
  const steps: [string, () => Promise<unknown>][] = [
    ['demo workspace', seedPipelineDemo],
    ['diagnosis benchmark', () => runBenchmark()],
  ];
  for (const [label, step] of steps)
    try {
      await timed(label, step);
    } catch (error) {
      console.warn(`[startup] ${label} failed; continuing without it.`, error);
    }
}

await timed('migrations', migrate);
// Set SEED_DEMO=false on a deployment that only serves real repositories.
if (process.env.SEED_DEMO !== 'false') await prepareDemo();

// Loaded last: the server opens the database and starts listening as it loads.
({ server } = await timed('server', () => import('./index')));
console.log(`[startup] ready in ${(performance.now() / 1000).toFixed(2)} s: ${timings.join(', ')}`);
