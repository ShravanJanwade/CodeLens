import { existsSync } from 'node:fs';
import { validateConfig } from './check-config.mjs';

// ============================================================
// Production entry point
// ============================================================
// Checks the configuration, then runs the compiled server in this
// same process: apps/api/src/start.ts, built by `pnpm build`.
// ============================================================

process.env.NODE_ENV = 'production';
const compiled = new URL('../apps/api/dist/start.mjs', import.meta.url);

try {
  validateConfig();
  if (!existsSync(compiled))
    throw new Error('The compiled server is missing. Run corepack pnpm build before starting production.');
  await import(compiled.href);
} catch (error) {
  console.error(error.code ? error : error.message);
  process.exit(1);
}
