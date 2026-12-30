// Run only in the fresh archive root prepared by run-suite-profile.py.
// V8 logpoints observe the production code; no resolution or registration hooks.
import { observe } from './profile-disposals.mjs';
import assert from 'node:assert/strict';
import { Session } from 'node:inspector/promises';
import { writeSync, readFileSync, realpathSync, existsSync } from 'node:fs';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { setImmediate as turn } from 'node:timers/promises';
import { createHash } from 'node:crypto';
import { runProfile } from '/opt/dsh/node_modules/@deepseek-ai/dsh/lib/profile-boot.js';
import { loadLayeredEnv } from '/opt/dsh/node_modules/@deepseek-ai/dsh-app-boot/lib/index.js';

const [, , profile, mode, patch] = process.argv;
const id = 'zichuan-suite', modules = '/opt/dsh/node_modules/';
const pkg = modules + id, entry = pkg + '/lib/index.js';
const dir = process.env.DSH_HOME + '/profiles/' + profile;
const url = path => pathToFileURL(path).href;
const source = p => readFileSync(p, 'utf8');
const json = p => JSON.parse(source(p));
const hash = p => createHash('sha256').update(readFileSync(p)).digest('hex');
const lib = name => `${modules}@deepseek-ai/${name}/lib/index.js`;
assert.equal(process.versions.node, '24.22.1');
assert.equal(profile, 'web');
assert.equal(process.env.HOME, process.cwd());
assert.equal(process.env.DSH_HOME, process.cwd() + '/home');
assert.ok(!process.env.NODE_OPTIONS && !process.env.NODE_PATH && !existsSync('node_modules'));
// Never parse a negative fixture in the observer before the real Loader runs.
const manifest = () => json(pkg + '/package.json');
const versions = Object.fromEntries(['dsh', 'dsh-app-boot', 'cordis', 'cordis-plugin-loader', 'dsh-plugin-manager'].map(name =>
  [name, json(`${modules}@deepseek-ai/${name}/package.json`).version]));
assert.equal(versions.dsh, '0.2.2-rc.1');
const error = e => ({ name: e.name, code: e.code, message: e.message, stack: e.stack, cause: e.cause && error(e.cause) });
let cycle = 0, seq = 0;
const events = [];
function emit(type, data = {}) {
  const row = { seq: ++seq, cycle, ns: String(process.hrtime.bigint()), type, ...data };
  events.push(row);
  console.log('TRACE ' + JSON.stringify(row));
}
function resources() {
  return {
    ...globalThis.__life.listeners(),
    listeners: Object.fromEntries(process.eventNames().map(k => [String(k), process.listenerCount(k)])),
    handles: process._getActiveHandles().map(h => ({ kind: h.constructor.name, fd: h.fd, pid: h.pid, listening: h.listening })),
    requests: process._getActiveRequests().map(r => r.constructor.name),
    resources: process.getActiveResourcesInfo().sort(),
  };
}
const session = new Session();
session.connect();
let inspectFailure;
function probe(ctx) {
  const tree = ctx.get('loader');
  const row = [...tree.entries()].find(e => e.options.id === id);
  const tools = ctx.get('tools'), web = ctx.get('webServer'), prompt = ctx.get('systemPrompt');
  const server = web?.server;
  inspectFailure = () => ({
    tools: [...(tools?.view().visible.keys() ?? [])].filter(k => k.startsWith('zichuan_')),
    routes: [...(web?.exact.keys() ?? []), ...(web?.prefixes.keys() ?? [])].filter(k => k.startsWith('/zichuan/')),
    sections: [...(prompt?.layers.global.sections.entries() ?? [])].map(([k]) => k).filter(k => k === 'zichuan-workflow'),
    probe: process.listenerCount('za:partial'), listening: !!server?.listening,
    hasFiber: !!row?.fiber, hasNamespace: !!row?.moduleNamespace, found: !!row,
    services: { tools: !!tools, web: !!web, prompt: !!prompt },
  });
  return inspectFailure();
}
globalThis.__profileTrace = { emit, error, probe };
await session.post('Debugger.enable');
await observe(session, lib, source, url);
async function watch(path, statement, action, when = 'true') {
  const lines = source(path).split('\n');
  const hits = lines.flatMap((line, i) => line.trim().startsWith(statement) &&
    (statement !== 'this.ctx.logger.error(error);' || lines[i - 2].includes('this.parent.tree.import(')) ? [i] : []);
  assert.equal(hits.length, 1, `${path}: ${statement}`);
  const condition = `(${when}) && (globalThis.__profileTrace.emit(${action}), false)`;
  await session.post('Debugger.setBreakpointByUrl', { url: url(path), lineNumber: hits[0], condition });
  emit('watch', { path, line: hits[0] + 1, statement, condition });
}
const boot = lib('dsh-app-boot'), loader = lib('cordis-plugin-loader');
const own = `this.options.id === '${id}'`;
await watch(boot, 'const interception = installRuntimeInterception(config.resolution);',
  `'ProfileRuntimeResolution', { dir:config.resolution.profileDir, entries:config.resolution.entries.filter(x=>['${id}','@deepseek-ai/schemastery','@deepseek-ai/dsh-tools'].includes(x.name)) }`);
await watch(boot, 'await ctx.plugin(Loader);', `'boot.Loader', {absoluteConfigPath,base:ctx.baseUrl}`);
await watch(boot, 'return result instanceof Promise ? result.then((resolved) => relocate(',
  `'resolver', {request,parent,url:result.url}`, `request.includes('zichuan-suite') || parent === '${url(entry)}'`);
await watch(boot, 'const required = new Set(failures.filter(', `'audit', {inactive:failures.map(x=>x.entry.options.id), ...globalThis.__profileTrace.probe(ctx)}`);
await watch(loader, 'if (actual.version !== suitePolicy.version)',
  `'identity',{name:actual.name,version:actual.version,metadata,file}`);
await watch(loader, 'const internal = tree.ctx.loader.internal;', `'identity.start',{requested,id}`);
await watch(loader, 'moduleNamespace = await this.parent.tree.import(', `'Entry._init', {name:this.options.name}`, own);
await watch(loader, 'if (this.ctx.loader.internal) return await this.ctx.loader.internal.import(',
  `'EntryTree.import', {name,base:this.ctx.baseUrl,internal:this.ctx.loader.internal?.version}`, `name.includes('${id}')`);
await watch(loader, 'this.ctx.logger.error(error);', `'import.error', globalThis.__profileTrace.error(error)`, own);
await watch(loader, 'this.fiber = this.ctx.registry.plugin(', `'registry.plugin', {id:this.options.id,namespace:moduleNamespace.name}`, own);
await watch(lib('cordis'), 'this._error = reason;', `'fiber.error', globalThis.__profileTrace.error(reason)`, `this.entry?.options.id==='${id}'`);
await watch(lib('cordis'), 'await Promise.all(this._disposables.clear().map(', `'unload',{uid:this.uid,count:this._disposables.length}`, `this.entry?.options.id==='${id}'`);
// The missing-file test must fail inside DSH, never while installing a logpoint.
if (mode !== 'tools-missing') {
  await watch(lib('dsh-tools'), 'const name = definition.name;', `'tool',{name:definition.name}`, `definition.name.startsWith('zichuan_')`);
}
await watch(lib('dsh-host-webserver'), 'table.set(route.path, route);', `'route',{name:route.path}`, `route.path.startsWith('/zichuan/')`);
await watch(lib('dsh-system-prompt'), 'return this.layers.effect(this.ctx, (layer) => layer.sections.insert(',
  `'section',{name:section.name}`, `section.name==='zichuan-workflow'`);
if (!['missing', 'dir-permission', 'permission'].includes(mode)) {
  await watch(entry, 'const settings = {', `'apply',{id:ctx.fiber.entry.options.id, uid:ctx.fiber.uid, context:ctx.constructor.name, inject:Object.keys(ctx.fiber.inject), tools:!!ctx.tools}`);
}
function resolution() {
  const seen = events.filter(e => e.type === 'resolver' && e.parent === url(entry));
  return seen.map(({ request, url }) => {
    if (!url?.startsWith('file:')) return { request, url, version: process.versions.node };
    const path = realpathSync(fileURLToPath(url));
    const meta = request.startsWith('.') ? manifest() : json(modules + request + '/package.json');
    return { request, url, path, name: meta.name, version: meta.version, sha256: hash(path) };
  });
}
let pending;
process.once('exit', code => {
  if (!pending) return;
  let inventory;
  try { inventory = pending(); } catch (e) { inventory = { observationError: error(e) }; }
  writeSync(1, 'TRACE ' + JSON.stringify({type:'earlyExit', cycle, code, ...inventory, ...resources()}) + '\n');
});
async function round(sibling = false) {
  emit('start', { mode, dir, patch, patchSha: hash(patch), versions, pid: process.pid,
    cwd: process.cwd(), ...resources() });
  const app = await runProfile({ profile, environment: loadLayeredEnv('dsh'), patchFiles: [patch],
    args: ['--host', '127.0.0.1', '--port', '0', '--no-open'] }).catch(e => {
    emit('boot.rejected', { ...error(e), ...inspectFailure?.(), ...resources() });
    throw e;
  });
  let inventory, fiber;
  try {
    const { ctx } = app, tree = ctx.get('loader'), tools = ctx.get('tools');
    const web = ctx.get('webServer'), server = web.server, prompt = ctx.get('systemPrompt');
    const plugins = [...tree.entries()].map(e => ({ id:e.options.id, name:e.options.name,
      namespace:e.moduleNamespace?.name, state:e.fiber?.state, disabled:e.disabled }));
    const rows = [...tree.entries()].filter(e => e.options.id === id);
    const target = rows[0];
    fiber = target?.fiber;
    inventory = () => ({
      tools: [...tools.view().visible.keys()].filter(k => k.startsWith('zichuan_')),
      routes: [...web.exact.keys(), ...web.prefixes.keys()].filter(k => k.startsWith('/zichuan/')),
      sections: [...prompt.layers.global.sections.entries()].map(([k]) => k).filter(k => k === 'zichuan-workflow'),
      listening: server.listening, state: fiber?.state, probe: process.listenerCount('za:partial'),
    });
    if (fiber) {
      try { await fiber.await(); emit('fiber.ready'); }
      catch (e) { emit('fiber.rejected', error(e)); }
    }
    emit('live', { ...inventory(), identity:fiber?.state === 2 ? manifest() : undefined, plugins, allTools:[...tools.view().visible.keys()], allRoutes:[...web.exact.keys(), ...web.prefixes.keys()],
      root:ctx.constructor.name, targetCount:rows.length, dependencies:resolution(), ...resources() });
    if (mode === 'overlap' && !sibling) {
      const saved = process.env.DSH_HOME;
      const before = resources().handlers;
      process.env.DSH_HOME += '-second';
      try { await round(true); } finally { process.env.DSH_HOME = saved; }
      assert.deepEqual(resources().handlers, before);
      emit('survivor', { ...inventory(), ...resources() });
    }
    if (['positive', 'restart'].includes(mode) && fiber?.state === 2) {
      await Promise.all([target.refresh(), target.refresh()]);
      await target.update({ name:target.options.name });
      await tree.await();
      emit('repeat', { ...inventory(), sameFiber:target.fiber === fiber, targets:[...tree.entries()].filter(e=>e.options.id===id).length });
    }
    if (mode === 'restart' && fiber?.state === 2) {
      await fiber.restart();
      await tree.await();
      emit('restart', { ...inventory(), targets:[...tree.entries()].filter(e=>e.options.id===id).length });
    }
  } finally {
    pending = inventory;
    emit('closing');
    const first = app.shutdown.shutdown(0), concurrent = app.shutdown.shutdown(0);
    emit('shutdown.concurrent', { same: first === concurrent });
    const failure = await first.then(() => undefined, e => e);
    const again = app.shutdown.shutdown(0);
    if (failure) {
      await assert.rejects(again, e => e === failure);
      emit('shutdown.rejected', error(failure));
      if (mode !== 'dispose-error') throw failure;
    } else await again;
    await turn(); await turn();
    pending = undefined;
    emit('closed', { same: first === concurrent && first === again, ...inventory?.(), ...resources() });
  }
}
try {
  const rounds = ['positive', 'pair'].includes(mode) ? 2 : 1;
  for (let i = 1; i <= rounds; i++) {
    cycle = i;
    await round();
  }
} catch (e) {
  emit('driver.error', error(e));
  process.exitCode = 1;
} finally {
  session.disconnect();
  delete globalThis.__profileTrace;
  process.once('beforeExit', code => emit('beforeExit', { code, ...resources() }));
}
