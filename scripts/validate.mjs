import { createRequire } from 'node:module';
import { readFileSync, readdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { resolve, join } from 'node:path';

const root = fileURLToPath(new URL('../', import.meta.url));
const require = createRequire(new URL('../app/package.json', import.meta.url));
const { parseDocument } = require('yaml');

function walk(dir) {
  return readdirSync(dir, { withFileTypes: true }).flatMap(entry => {
    const path = join(dir, entry.name);
    return entry.isDirectory() ? walk(path) : /\.ya?ml$/.test(path) ? [path] : [];
  });
}

const paths = ['.github', 'infra', 'deploy', 'argocd'].flatMap(dir => walk(resolve(root, dir)));
let workflow;
for (const path of paths) {
  const doc = parseDocument(readFileSync(path, 'utf8'), { uniqueKeys: true });
  if (doc.errors.length) throw new Error(`${path}: ${doc.errors[0].message}`);
  const data = doc.toJS();
  if (path.replace(/\\/g, '/').endsWith('.github/workflows/ci.yml')) workflow = data;
}

if (!workflow) throw new Error('Missing .github/workflows/ci.yml');
for (const event of ['push', 'pull_request']) {
  const ignored = workflow.on?.[event]?.['paths-ignore'] ?? [];
  if (!ignored.includes('deploy/**')) {
    throw new Error(`ci.yml on.${event}.paths-ignore must include "deploy/**" to prevent GitOps commit loops`);
  }
}
const requiredJobs = ['build', 'test', 'publish_image', 'update_gitops'];
for (const job of requiredJobs) {
  if (!workflow.jobs?.[job]) throw new Error(`ci.yml missing required job: ${job}`);
}
console.log(`Validated ${paths.length} YAML files and ${Object.keys(workflow.jobs).length} GitHub Actions jobs.`);
