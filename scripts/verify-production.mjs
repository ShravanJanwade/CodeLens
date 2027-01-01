import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { mkdtemp, readdir, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, resolve, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { createServer } from 'node:net';
import { randomBytes } from 'node:crypto';
import { validateConfig } from './check-config.mjs';

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const directory = await mkdtemp(join(tmpdir(), 'codelens-production-'));
const probe = createServer();
await new Promise((resolve) => probe.listen(0, '127.0.0.1', resolve));
const port = probe.address().port;
await new Promise((resolve) => probe.close(resolve));
const env = {
  ...process.env,
  NODE_ENV: 'production',
  CODELENS_TEST: 'false',
  PUBLIC_DEMO: 'false',
  APP_ORIGIN: 'https://verification.example',
  CORS_ORIGIN: 'https://verification.example',
  DATABASE_URL: join(directory, 'smoke.db'),
  PORT: String(port),
  AI_PROVIDER: 'demo',
  JWT_SECRET: randomBytes(48).toString('hex'),
  TOKEN_ENCRYPTION_KEY: randomBytes(48).toString('hex'),
  GITHUB_CLIENT_ID: '',
  GITHUB_CLIENT_SECRET: '',
};
validateConfig(env);
const base = `http://127.0.0.1:${port}`;
let server;

/** Starts the app the way the container does, and waits until it answers. */
async function start() {
  let output = '';
  server = spawn(process.execPath, [resolve(root, 'scripts/start-production.mjs')], {
    cwd: root,
    env,
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  server.stdout.on('data', (d) => (output += d));
  server.stderr.on('data', (d) => (output += d));
  for (let attempt = 0; attempt < 100 && server.exitCode === null; attempt++) {
    try {
      if ((await fetch(`${base}/health`)).ok) return;
    } catch {}
    await new Promise((resolve) => setTimeout(resolve, 100));
  }
  assert.fail(`Production API failed to start: ${output}`);
}

async function stop() {
  if (!server || server.exitCode !== null || server.signalCode !== null) return;
  const exited = new Promise((resolve) => server.once('exit', resolve));
  server.kill('SIGTERM');
  await exited;
}

const data = async (path, options) => (await (await fetch(base + path, options)).json()).data;

/** What the public demo needs, rebuilt by every start. */
async function checkDemo() {
  const demo = '/api/v1/repositories/demo-commerce-platform';
  const { environments, stats } = await data(`${demo}/delivery-overview`);
  assert.equal(environments.length, 5);
  assert(stats.diagnosedFailures >= 5);
  const benchmark = await data('/api/v1/diagnosis/benchmark');
  assert(benchmark.categoryAccuracy >= 0.85, `Diagnosis accuracy is ${benchmark.categoryAccuracy}.`);
  return { runs: stats.windowRuns, scoredAt: benchmark.ranAt };
}

try {
  await start();
  const { startup } = await (await fetch(`${base}/health`)).json();
  assert(startup.ms > 0 && startup.steps.migrations >= 0, '/health does not say how long the start took.');
  const firstStart = await checkDemo();
  let document = '';
  for (const route of ['/', '/login', '/repositories', '/investigations']) {
    const response = await fetch(base + route);
    assert.equal(response.status, 200, route);
    assert.match(response.headers.get('content-type'), /text\/html/);
    document = await response.text();
    assert.match(document, /<div id="root">/);
  }
  const asset = document.match(/src="(\/assets\/[^\"]+\.js)"/)[1];
  assert.equal((await fetch(base + asset)).status, 200);
  const absent = await fetch(base + '/assets/missing.js');
  assert.equal(absent.status, 404);
  assert.equal(absent.headers.get('cache-control'), null, 'A missing asset must not be kept.');
  // The film: seeking needs ranges, and without caching every visit streams it again.
  const built = await readdir(resolve(root, 'apps/web/dist/assets'));
  const film = await fetch(`${base}/assets/${built.find((name) => name.endsWith('.mp4'))}`, {
    headers: { Range: 'bytes=0-1' },
  });
  assert.equal(film.status, 206);
  assert.match(film.headers.get('content-range'), /^bytes 0-1\/\d+$/);
  assert.equal(film.headers.get('content-type'), 'video/mp4');
  assert.match(film.headers.get('cache-control'), /immutable/);
  assert.equal((await film.arrayBuffer()).byteLength, 2);
  const kept = await fetch(film.url, { headers: { 'If-None-Match': film.headers.get('etag') } });
  assert.equal(kept.status, 304);
  const captions = await fetch(`${base}/assets/${built.find((name) => name.endsWith('.vtt'))}`);
  assert.match(captions.headers.get('content-type'), /^text\/vtt/);
  assert.match(await captions.text(), /^WEBVTT/);
  const missing = await fetch(base + '/api/v1/missing');
  assert.equal(missing.status, 404);
  assert.equal((await missing.json()).error.code, 'NOT_FOUND');
  const signup = await fetch(base + '/api/v1/auth/register', {
    method: 'POST',
    headers: { Origin: env.APP_ORIGIN, 'Content-Type': 'application/json' },
    body: JSON.stringify({
      name: 'Production verification',
      email: 'smoke@example.test',
      password: randomBytes(20).toString('hex'),
    }),
  });
  assert.equal(signup.status, 201);
  const cookie = signup.headers.get('set-cookie');
  assert.match(cookie, /HttpOnly/i);
  assert.match(cookie, /Secure/i);
  assert.match(cookie, /SameSite=Lax/i);
  const session = cookie.split(';')[0];
  const identity = await fetch(base + '/api/v1/auth/status', { headers: { Cookie: session } });
  assert.equal((await identity.json()).data.user.email, 'smoke@example.test');
  const crossSite = await fetch(base + '/api/v1/auth/logout', {
    method: 'POST',
    headers: { Origin: 'https://untrusted.example', Cookie: session },
  });
  assert.equal(crossSite.status, 403);

  // Waking up: the same database again. Accounts stay and the demo is rebuilt, not added to.
  await stop();
  await start();
  const secondStart = await checkDemo();
  assert.equal(secondStart.runs, firstStart.runs);
  assert(secondStart.scoredAt > firstStart.scoredAt, 'Each start scores the engine it runs.');
  const { user } = await data('/api/v1/auth/status', { headers: { Cookie: session } });
  assert.equal(user.email, 'smoke@example.test');
  console.log(
    'Production smoke passed: SPA deep links, built assets, the film, API 404s, the demo, persisted login, secure cookies, cross-origin protection, and a second start.',
  );
} finally {
  await stop();
  assert(
    directory.startsWith(join(tmpdir(), 'codelens-production-')),
    'Refuse cleanup outside the generated test directory.',
  );
  await rm(directory, { recursive: true, force: true });
}
