import { after, before, test } from 'node:test';
import assert from 'node:assert/strict';
import { fork, ChildProcess } from 'node:child_process';
import { randomBytes } from 'node:crypto';
import { mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

let child: ChildProcess;
let base: string;
const key = process.env.RELEASELAB_API_KEY ?? randomBytes(32).toString('hex');

async function startApi(env: NodeJS.ProcessEnv): Promise<{ proc: ChildProcess; url: string }> {
  const proc = fork(resolve('dist/main.js'), [], {
    env: { ...process.env, PORT: '0', ...env },
    stdio: ['ignore', 'ignore', 'ignore', 'ipc'],
  });
  const url = await new Promise<string>((done, reject) => {
    const timeout = setTimeout(() => reject(new Error('API startup timed out')), 15000);
    proc.once('error', error => { clearTimeout(timeout); reject(error); });
    proc.once('exit', () => { clearTimeout(timeout); reject(new Error('API exited before readiness')); });
    proc.once('message', (message: { port: number }) => {
      clearTimeout(timeout); done(`http://127.0.0.1:${message.port}`);
    });
  });
  return { proc, url };
}

async function stopApi(proc?: ChildProcess) {
  if (proc && proc.exitCode === null) {
    await new Promise<void>(done => { proc.once('exit', () => done()); proc.kill(); });
  }
}

before(async () => {
  if (process.env.CI && !process.env.RELEASELAB_API_KEY) throw new Error('CI requires an injected API key');
  const started = await startApi({ RELEASELAB_API_KEY: key, APP_VERSION: '1.2.3', COMMIT_SHA: 'a'.repeat(40) });
  child = started.proc;
  base = started.url;
});
after(async () => { await stopApi(child); });

test('health and exact build metadata', async () => {
  assert.deepEqual(await (await fetch(`${base}/health`)).json(), { status: 'ok' });
  assert.deepEqual(await (await fetch(`${base}/version`)).json(), { version: '1.2.3', commitSha: 'a'.repeat(40) });
});

test('API key authorizes writes; missing and wrong keys cannot modify data', async () => {
  const post = (apiKey?: string, body = { version: '2.0.0', notes: 'integration' }) => fetch(`${base}/releases`, {
    method: 'POST', headers: { 'content-type': 'application/json', ...(apiKey ? { 'x-api-key': apiKey } : {}) },
    body: JSON.stringify(body),
  });
  for (const invalid of [undefined, 'incorrect-api-key']) {
    const response = await post(invalid);
    assert.equal(response.status, 401);
    assert.equal((await (await fetch(`${base}/releases`)).json() as unknown[]).length, 1);
  }
  const response = await post(key);
  assert.equal(response.status, 201);
  const release = await response.json() as { version: string; id: string };
  assert.equal(release.version, '2.0.0');
  assert.ok(release.id);
  assert.equal((await (await fetch(`${base}/releases`)).json() as unknown[]).length, 2);
  assert.equal((await post(key, { version: 'invalid', notes: '' })).status, 400);
  const extra = await fetch(`${base}/releases`, {
    method: 'POST', headers: { 'content-type': 'application/json', 'x-api-key': key },
    body: JSON.stringify({ version: '2.0.1', admin: true }),
  });
  assert.equal(extra.status, 400);
});

test('API key loaded from RELEASELAB_API_KEY_FILE (Vault Agent Injector path)', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'releaselab-key-'));
  const filePath = join(dir, 'api-key');
  const fileKey = randomBytes(32).toString('hex');
  writeFileSync(filePath, `${fileKey}\n`, { mode: 0o600 });
  const env: NodeJS.ProcessEnv = { ...process.env, RELEASELAB_API_KEY_FILE: filePath, APP_VERSION: '1.2.4', COMMIT_SHA: 'b'.repeat(40) };
  delete env.RELEASELAB_API_KEY;
  let proc: ChildProcess | undefined;
  try {
    const started = await startApi(env);
    proc = started.proc;
    const unauthorized = await fetch(`${started.url}/releases`, {
      method: 'POST', headers: { 'content-type': 'application/json', 'x-api-key': key },
      body: JSON.stringify({ version: '3.0.0' }),
    });
    assert.equal(unauthorized.status, 401);
    const authorized = await fetch(`${started.url}/releases`, {
      method: 'POST', headers: { 'content-type': 'application/json', 'x-api-key': fileKey },
      body: JSON.stringify({ version: '3.0.0', notes: 'vault-file' }),
    });
    assert.equal(authorized.status, 201);
  } finally {
    await stopApi(proc);
    rmSync(dir, { recursive: true, force: true });
  }
});
