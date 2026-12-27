// Smoke test for AI Space.app: builds it, then launches it three times against an
// isolated AI Space server (temp HOME, temp database, free port).
//   1. Server down  -> the app starts it and shows the UI (dialogs + external links checked).
//   2. Server up    -> the app just connects.
//   3. Start fails  -> the app shows an error page.
//   4. The `aispace` command -> the app starts it and shows the UI.
// Needs a built AI Space checkout (https://github.com/tawfiknasser/AISpace, "npm run build"):
// AI_SPACE_REPO or ~/AISpace.
import { execFileSync, spawn } from 'node:child_process';
import fs from 'node:fs';
import net from 'node:net';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const repo = path.resolve(process.env.AI_SPACE_REPO ?? path.join(os.homedir(), 'AISpace'));
if (!['client/dist/index.html', 'server/dist/index.js'].every((file) => fs.existsSync(path.join(repo, file)))) {
  console.error(`AI Space is not built in ${repo}. Run "npm run build" there or set AI_SPACE_REPO.`);
  process.exit(1);
}

const root = fs.mkdtempSync(path.join(os.tmpdir(), 'ai-space-desktop-'));
let failures = 0;
const check = (ok, label, detail = '') => {
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${label}${ok || !detail ? '' : `: ${detail}`}`);
  if (!ok) failures += 1;
};

const freePort = () => new Promise((resolve, reject) => {
  const server = net.createServer();
  server.listen(0, '127.0.0.1', () => { const { port } = server.address(); server.close(() => resolve(port)); });
  server.on('error', reject);
});

const listeners = (port) => {
  try { return execFileSync('lsof', ['-ti', `tcp:${port}`, '-sTCP:LISTEN'], { encoding: 'utf8' }).split('\n').filter(Boolean); } catch { return []; }
};

console.log(`Building into ${root}…`);
execFileSync('bash', [path.join(here, '..', 'macos', 'build.sh'), '--out', root, '--repo', repo], { stdio: 'inherit' });
const binary = path.join(root, 'AI Space.app', 'Contents', 'MacOS', 'AISpace');
const bundled = JSON.parse(fs.readFileSync(path.join(root, 'AI Space.app', 'Contents', 'Resources', 'config.json'), 'utf8'));
check(bundled.repo === repo, 'bundled config points at the AI Space checkout', bundled.repo);

const commandRoot = path.join(root, 'command');
execFileSync('bash', [path.join(here, '..', 'macos', 'build.sh'), '--out', commandRoot, '--command', path.join(repo, 'bin', 'aispace.mjs')], { stdio: 'inherit' });
const commandConfig = JSON.parse(fs.readFileSync(path.join(commandRoot, 'AI Space.app', 'Contents', 'Resources', 'config.json'), 'utf8'));
check(commandConfig.repo === undefined && /aispace\.mjs' --no-open$/.test(commandConfig.startCommand),
  'bundled config can start the aispace command', JSON.stringify(commandConfig));

// Stubs keep the test server away from Terminal and Copilot.
const bin = path.join(root, 'bin');
fs.mkdirSync(bin);
for (const name of ['osascript', 'copilot']) {
  fs.writeFileSync(path.join(bin, name), '#!/bin/sh\nexit 0\n');
  fs.chmodSync(path.join(bin, name), 0o755);
}

const port = await freePort();
const serverUrl = `http://127.0.0.1:${port}`;
const home = path.join(root, 'home');
const env = {
  HOME: home, PORT: String(port), PATH: `${bin}:${process.env.PATH}`,
  CLI_MANAGER_HOST: '127.0.0.1', CLI_MANAGER_ALLOWED_ORIGINS: '',
  // The server installs a LaunchAgent in the real account (not $HOME) unless told not to.
  CLI_MANAGER_GUI_HELPER: '0', CLI_MANAGER_GUI_HELPER_DIR: path.join(root, 'gui-helper'),
  CLI_MANAGER_DATA_DIR: path.join(home, '.cli-manager'),
  CLI_MANAGER_DB_PATH: path.join(root, 'app.db'),
  CLI_MANAGER_FLOW_DIR: path.join(root, 'flows'),
  CLI_MANAGER_WORKSPACES_DIR: path.join(root, 'workspaces'),
  CLI_MANAGER_SCHEDULED_AGENTS_DIR: path.join(root, 'agents'),
  CLI_MANAGER_SESSION_STATE_DIR: path.join(home, '.copilot', 'session-state'),
  COPILOT_APP_DB_PATH: path.join(root, 'copilot-app.db'),
  COPILOT_SESSION_STORE_PATH: path.join(root, 'copilot.db'),
};
const config = (overrides = {}) => {
  const file = path.join(root, `config-${Math.random().toString(36).slice(2)}.json`);
  fs.writeFileSync(file, JSON.stringify({
    repo, nodeBin: bundled.nodeBin, serverUrl, uiUrls: [serverUrl],
    startCommand: 'cd server && exec node_modules/.bin/tsx src/index.ts',
    logFile: path.join(root, 'server.log'), env, startTimeoutSeconds: 90, loginShell: false, ...overrides,
  }));
  return file;
};

const launch = (configFile, name, timeoutMs = 150_000) => new Promise((resolve) => {
  const report = path.join(root, `${name}.json`);
  const child = spawn(binary, [], {
    env: { ...process.env, AI_SPACE_DESKTOP_CONFIG: configFile, AI_SPACE_DESKTOP_REPORT: report, AI_SPACE_DESKTOP_TEST: '1' },
    stdio: 'ignore',
  });
  const timer = setTimeout(() => child.kill('SIGKILL'), timeoutMs);
  child.on('exit', () => {
    clearTimeout(timer);
    resolve(fs.existsSync(report) ? { ...JSON.parse(fs.readFileSync(report, 'utf8')), png: `${report}.png` } : null);
  });
});

try {
  const first = await launch(config(), 'first');
  check(first !== null, 'first launch wrote a report');
  if (first) {
    check(first.startedServer === true, 'app started the server when it was down');
    check(listeners(port).length > 0, 'server keeps running after the app quits');
    check(first.uiUrl === serverUrl, 'UI loaded from the server', first.uiUrl);
    check(first.toolbar === true, 'AI Space toolbar rendered', first.text);
    check(/AISpaceDesktop\//.test(first.userAgent), 'user agent names the desktop app', first.userAgent);
    check(first.prompt === 'Copy (auto)', 'window.prompt works', String(first.prompt));
    check(first.confirm === true, 'window.confirm works', String(first.confirm));
    check(first.dialogs?.map((d) => d.kind).join(',') === 'prompt,confirm,alert', 'native dialogs shown', JSON.stringify(first.dialogs));
    check(JSON.stringify(first.external) === JSON.stringify(['https://example.com/open', 'https://example.com/nav']),
      'outside links go to the browser', JSON.stringify(first.external));
    check(first.urlAfterExternal?.startsWith(serverUrl), 'window stays on AI Space', first.urlAfterExternal);
    check(fs.existsSync(first.png) && fs.statSync(first.png).size > 10_000, 'snapshot saved', first.png);
  }

  const second = await launch(config(), 'second');
  check(second?.startedServer === false && second?.toolbar === true, 'second launch reuses the running server', JSON.stringify(second));

  for (const pid of listeners(port)) process.kill(Number(pid), 'SIGTERM');
  await new Promise((resolve) => setTimeout(resolve, 1500));
  const failing = await launch(config({ startCommand: 'echo boom; exit 3', startTimeoutSeconds: 3 }), 'failing', 30_000);
  check(failing?.startedServer === true && /did not start/.test(failing?.error ?? ''), 'failed start shows an error', JSON.stringify(failing));

  const viaCommand = await launch(config({
    repo: undefined, startCommand: `exec ${JSON.stringify(path.join(repo, 'bin', 'aispace.mjs'))} --no-open --port ${port}`,
  }), 'command');
  check(viaCommand?.startedServer === true && viaCommand?.toolbar === true, 'app starts the aispace command', JSON.stringify(viaCommand));
} finally {
  for (const pid of listeners(port)) process.kill(Number(pid), 'SIGKILL');
  if (failures === 0 && !process.env.KEEP) fs.rmSync(root, { recursive: true, force: true });
  else console.log(`Kept test files in ${root}`);
}

console.log(failures === 0 ? 'All desktop checks passed.' : `${failures} desktop check(s) failed.`);
process.exit(failures === 0 ? 0 : 1);
