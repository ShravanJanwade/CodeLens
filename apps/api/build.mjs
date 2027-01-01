// Compiles the production server: src/start.ts and everything it imports, as
// plain JavaScript in dist/. The result needs no node_modules and no TypeScript
// loader, which is what lets the hosted app start in about a second.
import { cpSync, existsSync, readFileSync, realpathSync, rmSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { build } from 'esbuild';

const here = dirname(fileURLToPath(import.meta.url));
const dist = join(here, 'dist');
rmSync(dist, { recursive: true, force: true });

await build({
  absWorkingDir: here,
  entryPoints: { start: 'src/start.ts' },
  outdir: dist,
  outExtension: { '.js': '.mjs' },
  bundle: true,
  platform: 'node',
  format: 'esm',
  target: 'node22',
  // Code behind import() goes in files of its own, read only when needed: above
  // all the TypeScript compiler, which only analysing a repository uses.
  splitting: true,
  external: [
    'libsql', // A native module, copied below.
    '@playwright/test', // Only the release rehearsal in CI drives a browser.
    'pg-native', // An optional part of pg that is not installed.
  ],
  // Some dependencies are CommonJS and call require().
  banner: {
    js: "import { createRequire as createRequireForBundle } from 'node:module'; const require = createRequireForBundle(import.meta.url);",
  },
  legalComments: 'external',
  logLevel: 'info',
});

// libsql comes with its loader and a binary for each platform, of which only this
// one's is installed. pnpm keeps them as links side by side; copy what they point to,
// so that dist/ still works once it is moved into the container image.
const database = createRequire(join(here, '../../packages/db/package.json'));
const client = createRequire(database.resolve('@libsql/client'));
const libsql = dirname(client.resolve('libsql'));
const { dependencies, optionalDependencies } = JSON.parse(readFileSync(join(libsql, 'package.json'), 'utf8'));
for (const name of ['libsql', ...Object.keys({ ...dependencies, ...optionalDependencies })]) {
  const source = join(libsql, '..', name);
  if (existsSync(source))
    cpSync(realpathSync(source), join(dist, 'node_modules', name), { recursive: true });
}
