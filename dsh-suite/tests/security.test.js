import test from 'node:test'
import assert from 'node:assert/strict'
import { mkdtemp, mkdir, open, lstat, readFile, readdir, rename, symlink, writeFile, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'
import { PassThrough } from 'node:stream'
import { spawn } from 'node:child_process'
import { createServer, request as httpRequest } from 'node:http'
import vm from 'node:vm'
import process from 'node:process'
import {
  HTTP_OPERATIONS,
  createBusyGate,
  createHttpBuildHandler,
  createPingHandler,
  createStatusHandler,
  HttpInputError,
  deliverFile,
  readJsonBody,
  runHttpProcess,
  safeName,
  validateHttpBuildRequest,
  normalizeMaxTimeoutMs,
  resolveModelTimeoutMs,
  formatDeliverFailure
} from '../lib/security.js'

async function fixture(t) {
  const root = await mkdtemp(join(tmpdir(), 'zichuan-pr4a-'))
  t.after(() => rm(root, { recursive: true, force: true }))
  const project = join(root, 'project')
  const deliver = join(root, 'deliver')
  await mkdir(project)
  await mkdir(deliver)
  return { root, project, deliver }
}

test('HTTP operations are a fixed executable/argv map', () => {
  assert.deepEqual(Object.keys(HTTP_OPERATIONS).sort(), ['build', 'node-version', 'test'])
  for (const operation of Object.values(HTTP_OPERATIONS)) {
    assert.equal(typeof operation.executable, 'string')
    assert.ok(Array.isArray(operation.argv))
  }
})

test('unknown operation and shell syntax are rejected', async (t) => {
  const { project } = await fixture(t)
  for (const operation of ['pnpm run build; id', 'build && id', '$(id)', 'build | cat', 'build > /tmp/x', 'build\n id', '/bin/sh']) {
    await assert.rejects(validateHttpBuildRequest({ operation }, project), HttpInputError)
  }
  assert.deepEqual((await validateHttpBuildRequest({ operation: 'build' }, project)).argv, ['run', 'build'])
  await assert.rejects(validateHttpBuildRequest({ operation: 'build', command: 'pnpm run build; id' }, project), HttpInputError)
})

test('timeout requires an integer within bounds', async (t) => {
  const { project } = await fixture(t)
  for (const timeoutMs of ['1000', 0, -1, 1000.5, 600001, null, true]) {
    await assert.rejects(validateHttpBuildRequest({ operation: 'test', timeoutMs }, project), HttpInputError)
  }
  assert.equal((await validateHttpBuildRequest({ operation: 'test', timeoutMs: 1000 }, project)).timeoutMs, 1000)
})

test('cwd is canonical and contained, including symlink escape', async (t) => {
  const { root, project } = await fixture(t)
  const outside = join(root, 'outside')
  await mkdir(outside)
  await symlink(outside, join(project, 'escape'))
  await assert.rejects(validateHttpBuildRequest({ operation: 'build', cwd: 'escape' }, project), HttpInputError)
  await assert.rejects(validateHttpBuildRequest({ operation: 'build', cwd: '../outside' }, project), HttpInputError)
  await assert.rejects(validateHttpBuildRequest({ operation: 'build', cwd: outside }, project), HttpInputError)
  assert.equal((await validateHttpBuildRequest({ operation: 'build', cwd: '.' }, project)).cwd, project)
})

test('request body uses exact UTF-8 byte limits and returns 413', async () => {
  const exact = new PassThrough()
  const expected = JSON.stringify({ value: '界'.repeat(2700) })
  const limit = Buffer.byteLength(expected)
  const parsed = readJsonBody(exact, limit)
  exact.end(Buffer.from(expected))
  assert.equal((await parsed).value.length, 2700)

  const oversized = new PassThrough()
  const rejected = readJsonBody(oversized, limit - 1)
  oversized.end(Buffer.from(expected))
  await assert.rejects(rejected, (error) => error instanceof HttpInputError && error.status === 413)
})

test('invalid JSON and non-object bodies are rejected', async () => {
  const invalid = new PassThrough()
  const badJson = readJsonBody(invalid)
  invalid.end('{')
  await assert.rejects(badJson, (error) => error.status === 400)
})

test('safeName rejects traversal, absolute and mixed separators', () => {
  for (const name of ['..', '../escape', '/tmp/x', 'a\\b', 'a/b', '.hidden', 'bad:name', 'bad\u0000name']) {
    assert.throws(() => safeName(name))
  }
  assert.equal(safeName('报告 1.txt'), '报告 1.txt')
})

test('deliver writes valid names in nested temporary directories', async (t) => {
  const { deliver } = await fixture(t)
  const result = await deliverFile({ deliverDir: deliver, subdir: 'reports/2026', name: '安全报告.txt', text: 'hello' })
  assert.equal(result.ok, true)
  assert.equal(result.bytes, 5)
  assert.equal(await readFile(result.path, 'utf8'), 'hello')
})

test('deliver copies regular source files through a staged stream', async (t) => {
  const { deliver, root } = await fixture(t)
  const source = join(root, 'artifact.bin')
  const content = Buffer.from('binary artifact\\0with bytes')
  await writeFile(source, content)
  const result = await deliverFile({ deliverDir: deliver, name: 'artifact.bin', sourcePath: source })
  assert.equal(result.ok, true)
  assert.equal(result.bytes, content.length)
  assert.deepEqual(await readFile(result.path), content)
})

test('deliver rejects symlink directory escape', async (t) => {
  const { root, deliver } = await fixture(t)
  const outside = join(root, 'outside')
  await mkdir(outside)
  await symlink(outside, join(deliver, 'escape'))
  await assert.rejects(deliverFile({ deliverDir: deliver, subdir: 'escape', name: 'x.txt', text: 'bad' }))
  assert.deepEqual(await readdir(outside), [])
})

test('same-target concurrent deliveries are atomic and never mix bytes', async (t) => {
  const { deliver } = await fixture(t)
  const results = await Promise.allSettled([
    deliverFile({ deliverDir: deliver, name: 'same.txt', text: 'A'.repeat(10000) }),
    deliverFile({ deliverDir: deliver, name: 'same.txt', text: 'B'.repeat(10000) })
  ])
  assert.equal(results.filter((result) => result.status === 'fulfilled').length, 1)
  const content = await readFile(join(deliver, 'same.txt'), 'utf8')
  assert.ok(content === 'A'.repeat(10000) || content === 'B'.repeat(10000))
})

test('deliver rejects symlink source paths', async (t) => {
  const { deliver, root } = await fixture(t)
  const source = join(root, 'source.txt')
  const alias = join(root, 'alias.txt')
  await writeFile(source, 'outside')
  await symlink(source, alias)
  await assert.rejects(deliverFile({ deliverDir: deliver, name: 'copy.txt', sourcePath: alias }))
  assert.deepEqual(await readdir(deliver), [])
})

test('cancelled deliver removes its staged temporary file', async (t) => {
  const { deliver } = await fixture(t)
  const controller = new AbortController()
  controller.abort()
  await assert.rejects(
    deliverFile({ deliverDir: deliver, name: 'cancel.txt', text: 'cancel me', signal: controller.signal }),
    (error) => error.name === 'AbortError'
  )
  assert.deepEqual(await readdir(deliver), [])
})

test('failed source copy removes its temporary file', async (t) => {
  const { deliver, root } = await fixture(t)
  await assert.rejects(deliverFile({ deliverDir: deliver, name: 'copy.txt', sourcePath: join(root, 'missing') }))
  assert.deepEqual(await readdir(deliver), [])
})

test('HTTP process uses shell:false and bounded output', async () => {
  const result = await runHttpProcess({
    executable: process.execPath,
    argv: ['-e', "process.stdout.write('x'.repeat(100000))"],
    cwd: process.cwd(),
    timeoutMs: 5000
  })
  assert.equal(result.code, 0)
  assert.ok(Buffer.byteLength(result.output) <= 64 * 1024)
  assert.equal(result.timedOut, false)
})

test('child environment excludes unapproved secret variables', async () => {
  let childEnv
  const result = await runHttpProcess({
    executable: process.execPath,
    argv: ['--version'],
    cwd: process.cwd(),
    timeoutMs: 5000,
    env: { PATH: process.env.PATH, HOME: process.env.HOME, SECRET_TOKEN: 'must-not-pass', API_KEY: 'must-not-pass' },
    spawnImpl: (...args) => {
      childEnv = args[2].env
      return spawn(...args)
    }
  })
  assert.equal(result.code, 0)
  assert.equal(childEnv.SECRET_TOKEN, undefined)
  assert.equal(childEnv.API_KEY, undefined)
})

test('abort signal is forwarded and settles as aborted', async () => {
  const controller = new AbortController()
  const promise = runHttpProcess({
    executable: process.execPath,
    argv: ['-e', 'setTimeout(() => {}, 30000)'],
    cwd: process.cwd(),
    timeoutMs: 10000,
    signal: controller.signal
  })
  setTimeout(() => controller.abort(), 50)
  const result = await promise
  assert.equal(result.aborted, true)
})


test('busy leases reject concurrent requests and cannot release a newer lease', () => {
  const gate = createBusyGate()
  const releaseFirst = gate.acquire()
  assert.equal(gate.busy, true)
  assert.equal(gate.acquire(), null)
  releaseFirst()
  const releaseSecond = gate.acquire()
  releaseFirst()
  assert.equal(gate.busy, true)
  releaseSecond()
  assert.equal(gate.busy, false)
})

test('request listeners are removed after success and oversize rejection', async () => {
  const req = new PassThrough()
  const parsed = readJsonBody(req)
  req.end('{"ok":true}')
  assert.deepEqual(await parsed, { ok: true })
  for (const event of ['data', 'end', 'error', 'aborted']) assert.equal(req.listenerCount(event), 0)

  const tooLarge = new PassThrough()
  const rejected = readJsonBody(tooLarge, 1)
  tooLarge.end('{"x":1}')
  await assert.rejects(rejected, (error) => error.status === 413)
  for (const event of ['data', 'end', 'error', 'aborted']) assert.equal(tooLarge.listenerCount(event), 0)
})

test('timeout kills the spawned process group including a descendant', async (t) => {
  if (process.platform === 'win32') return
  const { root } = await fixture(t)
  const pidFile = join(root, 'descendant.pid')
  let groupPid = null
  const script = [
    "const { spawn } = require('node:child_process')",
    "const fs = require('node:fs')",
    "const child = spawn(process.execPath, ['-e', 'setInterval(() => {}, 1000)'], { stdio: 'ignore' })",
    "fs.writeFileSync(" + JSON.stringify(pidFile) + ", String(child.pid))",
    "setInterval(() => {}, 1000)"
  ].join(';')
  const result = await runHttpProcess({
    executable: process.execPath,
    argv: ['-e', script],
    cwd: root,
    timeoutMs: 250,
    spawnImpl: (...args) => {
      const child = spawn(...args)
      groupPid = child.pid
      return child
    }
  })
  assert.equal(result.timedOut, true)
  const descendantPid = Number(await readFile(pidFile, 'utf8'))
  assert.ok(groupPid > 0 && descendantPid > 0)
  let exited = false
  for (let attempt = 0; attempt < 30; attempt += 1) {
    try { process.kill(descendantPid, 0) } catch (error) {
      if (error.code === 'ESRCH') { exited = true; break }
      throw error
    }
    await new Promise((resolve) => setTimeout(resolve, 50))
  }
  assert.equal(exited, true, 'descendant should exit with its process group')
})


async function startHost(t, handler) {
  const server = createServer(handler)
  await new Promise((resolve, reject) => {
    server.once('error', reject)
    server.listen(0, '127.0.0.1', resolve)
  })
  t.after(() => new Promise((resolve) => server.close(resolve)))
  const address = server.address()
  return 'http://127.0.0.1:' + address.port
}

test('isolated HTTP host returns structured 413 and stable 4xx responses', async (t) => {
  const { project } = await fixture(t)
  const base = await startHost(t, createHttpBuildHandler({ projectRoot: project, runProcess: async () => ({ code: 0, timedOut: false, aborted: false, durationMs: 1, output: 'ok' }) }))
  const oversized = await fetch(base + '/zichuan/api/build', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ operation: 'build', padding: 'x'.repeat(9000) }) })
  assert.equal(oversized.status, 413)
  assert.equal((await oversized.json()).error, 'payload_too_large')

  const invalid = await fetch(base + '/zichuan/api/build', { method: 'POST', headers: { 'content-type': 'application/json' }, body: '{' })
  assert.equal(invalid.status, 400)
  assert.equal((await invalid.json()).error, 'invalid_request')

  const wrongType = await fetch(base + '/zichuan/api/build', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ operation: ['build'] }) })
  assert.equal(wrongType.status, 400)

  const success = await fetch(base + '/zichuan/api/build', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ operation: 'test', timeoutMs: 1000 }) })
  assert.equal(success.status, 200)
  assert.equal((await success.json()).ok, true)
})

test('isolated HTTP host cancels its process when the client disconnects', async (t) => {
  const { project } = await fixture(t)
  let startedResolve
  const started = new Promise((resolve) => { startedResolve = resolve })
  let aborted = false
  const base = await startHost(t, createHttpBuildHandler({
    projectRoot: project,
    runProcess: ({ signal }) => new Promise((resolve) => {
      startedResolve()
      signal.addEventListener('abort', () => {
        aborted = true
        resolve({ code: -1, timedOut: false, aborted: true, durationMs: 1, output: '' })
      }, { once: true })
    })
  }))
  const url = new URL(base + '/zichuan/api/build')
  const req = httpRequest({ hostname: url.hostname, port: url.port, path: url.pathname, method: 'POST', headers: { 'content-type': 'application/json' } })
  req.on('error', () => {})
  req.end(JSON.stringify({ operation: 'build', timeoutMs: 10000 }))
  await started
  req.destroy()
  for (let attempt = 0; attempt < 20 && !aborted; attempt += 1) await new Promise((resolve) => setTimeout(resolve, 25))
  assert.equal(aborted, true)
})

test('isolated HTTP host preserves busy state across concurrent requests', async (t) => {
  const { project } = await fixture(t)
  let finishFirst
  let startedResolve
  const started = new Promise((resolve) => { startedResolve = resolve })
  let runCount = 0
  const base = await startHost(t, createHttpBuildHandler({
    projectRoot: project,
    runProcess: () => {
      runCount += 1
      if (runCount > 1) return Promise.resolve({ code: 0, timedOut: false, aborted: false, durationMs: 1, output: 'ok' })
      return new Promise((resolve) => {
        finishFirst = resolve
        startedResolve()
      })
    }
  }))
  const first = fetch(base + '/zichuan/api/build', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ operation: 'build' }) })
  await started
  const second = await fetch(base + '/zichuan/api/build', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ operation: 'test' }) })
  assert.equal(second.status, 429)
  finishFirst({ code: 0, timedOut: false, aborted: false, durationMs: 1, output: 'ok' })
  assert.equal((await first).status, 200)
  const third = await fetch(base + '/zichuan/api/build', { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ operation: 'test' }) })
  assert.equal(third.status, 200)
})

test('client lifecycle and HTTP error contracts remain wired', async () => {
  const client = await readFile(new URL('../lib/client.js', import.meta.url), 'utf8')
  assert.match(client, /res\.ok/)
  assert.match(client, /invalid JSON response/)
  assert.match(client, /clearInterval\(timer\)/)
  assert.match(client, /controller\.abort\(\)/)
  assert.match(client, /statusControllers\.forEach/)
  assert.match(client, /aria-disabled/)
  assert.match(client, /clipboard\.writeText/)
  assert.match(client, /delete SEATS\[name\]/)
})

/* ---------------------------------------------------------------------------
 * PR4A-11 / PR4A-12 / PR4A-13 / PR4A-14: server behavior regressions
 * ------------------------------------------------------------------------- */

test('build handler enforces application/json content-type before reading or spawning', async (t) => {
  const { project } = await fixture(t)
  let runs = 0
  const base = await startHost(t, createHttpBuildHandler({
    projectRoot: project,
    runProcess: async () => { runs += 1; return { code: 0, timedOut: false, aborted: false, durationMs: 1, output: 'ok' } }
  }))

  for (const contentType of ['text/plain;charset=UTF-8', 'application/x-www-form-urlencoded', 'text/json']) {
    const res = await fetch(base + '/zichuan/api/build', { method: 'POST', headers: { 'content-type': contentType }, body: '{"operation":"test"}' })
    assert.equal(res.status, 400, 'expected 400 for ' + contentType)
    assert.equal((await res.json()).error, 'invalid_request')
  }

  // Raw HTTP request with no Content-Type header at all.
  const url = new URL(base + '/zichuan/api/build')
  const noHeaderStatus = await new Promise((resolve, reject) => {
    const body = '{"operation":"test"}'
    const req = httpRequest({
      hostname: url.hostname,
      port: url.port,
      path: url.pathname,
      method: 'POST',
      headers: { 'content-length': Buffer.byteLength(body) }
    }, (res) => { res.resume(); res.on('end', () => resolve(res.statusCode)) })
    req.on('error', reject)
    req.end(body)
  })
  assert.equal(noHeaderStatus, 400)
  assert.equal(runs, 0)

  // Media type check is case-insensitive and allows parameters such as charset.
  const ok = await fetch(base + '/zichuan/api/build', { method: 'POST', headers: { 'content-type': 'Application/JSON; charset=UTF-8' }, body: '{"operation":"test"}' })
  assert.equal(ok.status, 200)
  assert.equal((await ok.json()).ok, true)
  assert.equal(runs, 1)

  const put = await fetch(base + '/zichuan/api/build', { method: 'PUT', headers: { 'content-type': 'application/json' }, body: '{"operation":"test"}' })
  assert.equal(put.status, 405)
  assert.equal(runs, 1)
})

test('status and ping handlers are GET-only and status omits internal path/profile fields', async (t) => {
  const statfsCalls = []
  const statusHandler = createStatusHandler({
    allowHttpBuild: true,
    version: '9.9.9-test',
    startedAt: Date.now() - 5000,
    sdcardPath: '/virtual-sdcard',
    rootPath: '/virtual-root',
    statfsImpl: async (p) => { statfsCalls.push(p); return { bavail: 10, bsize: 1e9 } }
  })
  const pingHandler = createPingHandler({ version: '9.9.9-test' })
  const base = await startHost(t, (req, res) => {
    if (req.url === '/zichuan/api/status') return statusHandler(req, res)
    if (req.url === '/zichuan/api/ping') return pingHandler(req, res)
    res.writeHead(404).end()
  })

  const res = await fetch(base + '/zichuan/api/status')
  assert.equal(res.status, 200)
  assert.match(res.headers.get('cache-control') || '', /no-store/)
  const body = await res.json()
  assert.equal(body.httpBuild, true)
  assert.equal(body.version, '9.9.9-test')
  assert.equal(body.node, process.version)
  assert.deepEqual(body.diskFreeGb, { sdcard: 10, root: 10 })
  assert.equal(typeof body.uptimeSec, 'number')
  assert.ok(statfsCalls.includes('/virtual-sdcard') && statfsCalls.includes('/virtual-root'))
  for (const field of ['cwd', 'deliverDir', 'profile', 'dsh']) assert.equal(field in body, false, field + ' must not be exposed')

  for (const method of ['POST', 'PUT', 'DELETE', 'PATCH', 'OPTIONS']) {
    const denied = await fetch(base + '/zichuan/api/status', { method, headers: { 'content-type': 'application/json' }, body: method === 'OPTIONS' ? undefined : '{}' })
    assert.equal(denied.status, 405, method + ' status must be 405')
    assert.equal((await denied.json()).error, 'method_not_allowed')
  }

  const pong = await fetch(base + '/zichuan/api/ping')
  assert.equal(pong.status, 200)
  assert.deepEqual(await pong.json(), { ok: true, version: '9.9.9-test' })
  for (const method of ['POST', 'DELETE']) {
    const denied = await fetch(base + '/zichuan/api/ping', { method, headers: { 'content-type': 'application/json' }, body: '{}' })
    assert.equal(denied.status, 405)
  }

  const offBase = await startHost(t, createStatusHandler({
    allowHttpBuild: false,
    version: '9.9.9-test',
    startedAt: Date.now(),
    statfsImpl: async () => { throw Object.assign(new Error('ENOENT'), { code: 'ENOENT' }) }
  }))
  const offStatus = await (await fetch(offBase + '/zichuan/api/status')).json()
  assert.equal(offStatus.httpBuild, false)
  assert.deepEqual(offStatus.diskFreeGb, { sdcard: -1, root: -1 })
})

test('status/ping wiring in index.js keeps DEC-04 default and model-side runShell untouched', async () => {
  const source = await readFile(new URL('../lib/index.js', import.meta.url), 'utf8')
  assert.match(source, /allowHttpBuild: z\.boolean\(\)\.default\(true\)/)
  assert.match(source, /allowHttpBuild: config\?\.allowHttpBuild \?\? true/)
  assert.match(source, /createStatusHandler\(\{/)
  assert.match(source, /createPingHandler\(\{/)
  assert.match(source, /spawn\('\/bin\/bash', \['-lc', command\]/)
  assert.match(source, /runShell\(args\.command, cwd, timeoutMs, exec\?\.signal\)/)
  assert.match(source, /Source boundary:/)
})

test('deliver rejects missing or dual text/sourcePath and never overwrites existing files', async (t) => {
  const { deliver, root } = await fixture(t)
  const source = join(root, 'src.txt')
  await writeFile(source, 'source')

  await assert.rejects(deliverFile({ deliverDir: deliver, name: 'a.txt' }), TypeError)
  await assert.rejects(deliverFile({ deliverDir: deliver, name: 'a.txt', text: 'a', sourcePath: source }), TypeError)
  assert.deepEqual(await readdir(deliver), [])

  await writeFile(join(deliver, 'existing.txt'), 'keep me')
  await assert.rejects(deliverFile({ deliverDir: deliver, name: 'existing.txt', text: 'overwrite' }))
  assert.equal(await readFile(join(deliver, 'existing.txt'), 'utf8'), 'keep me')
  assert.deepEqual(await readdir(deliver), ['existing.txt'], 'failed no-replace commit leaves no temp files')
})

/* ---------------------------------------------------------------------------
 * Dependency-free client behavior harness (node:vm + React hook shim + fake timers)
 * ------------------------------------------------------------------------- */

function createClientHarness(clientSource, sharedSeats, overrides = {}) {
  const timeouts = new Map()
  const intervals = new Map()
  const winListeners = new Map()
  const calls = []
  const mounted = new Set()
  let nextTimerId = 1
  let factory = null
  let currentInstance = null

  const fakeSetTimeout = (fn, ms) => { const id = nextTimerId++; timeouts.set(id, { fn, ms }); return id }
  const fakeClearTimeout = (id) => { timeouts.delete(id) }
  const fakeSetInterval = (fn, ms) => { const id = nextTimerId++; intervals.set(id, { fn, ms }); return id }
  const fakeClearInterval = (id) => { intervals.delete(id) }

  const window = {
    __ModuleLoader__: { load(def) { factory = def.factory } },
    ...(sharedSeats ? { __ZICHUAN_SEATS__: sharedSeats } : {}),
    setTimeout: fakeSetTimeout,
    clearTimeout: fakeClearTimeout,
    setInterval: fakeSetInterval,
    clearInterval: fakeClearInterval,
    addEventListener(type, fn) {
      if (!winListeners.has(type)) winListeners.set(type, new Set())
      winListeners.get(type).add(fn)
    },
    removeEventListener(type, fn) { winListeners.get(type)?.delete(fn) },
    getSelection: () => ({ removeAllRanges() {}, addRange() {} })
  }
  const document = {
    getElementById: () => ({ id: 'zichuan-suite-style' }),
    createElement: (tag) => ({ tagName: String(tag).toUpperCase(), style: {}, setAttribute() {}, getAttribute: () => null }),
    head: { appendChild() {} },
    querySelectorAll: () => []
  }
  if (overrides.document) Object.assign(document, overrides.document)

  const Fragment = '__FRAGMENT__'
  function createElement(type, props, ...children) {
    return { type, props: { ...(props || {}), children } }
  }
  function depsChanged(a, b) {
    if (!a || !b || a.length !== b.length) return true
    for (let i = 0; i < a.length; i += 1) if (!Object.is(a[i], b[i])) return true
    return false
  }
  function renderBody(inst) {
    inst.renders += 1
    inst.hookIndex = 0
    const prev = currentInstance
    currentInstance = inst
    try {
      inst.output = inst.Component()
      const pending = inst.pendingEffects.splice(0)
      for (const eff of pending) {
        if (eff.prevCleanup) eff.prevCleanup()
        const cleanup = eff.fn()
        eff.hook.cleanup = typeof cleanup === 'function' ? cleanup : undefined
        eff.hook.deps = eff.deps
      }
    } finally {
      currentInstance = prev
    }
  }
  function scheduleRender(inst) {
    if (inst.unmounted) return
    if (inst.rendering) { inst.rerender = true; return }
    inst.rendering = true
    try {
      let rounds = 0
      do {
        inst.rerender = false
        renderBody(inst)
        rounds += 1
      } while (inst.rerender && rounds < 50)
    } finally {
      inst.rendering = false
    }
  }
  const ReactShim = {
    createElement,
    Fragment,
    useState(initial) {
      const inst = currentInstance
      const i = inst.hookIndex++
      if (!(i in inst.hooks)) inst.hooks[i] = { value: typeof initial === 'function' ? initial() : initial }
      const hook = inst.hooks[i]
      return [hook.value, (next) => {
        const value = typeof next === 'function' ? next(hook.value) : next
        if (Object.is(value, hook.value)) return
        hook.value = value
        scheduleRender(inst)
      }]
    },
    useEffect(fn, deps) {
      const inst = currentInstance
      const i = inst.hookIndex++
      const prev = inst.hooks[i]
      if (!prev || depsChanged(prev.deps, deps)) {
        const hook = prev || {}
        inst.hooks[i] = hook
        inst.pendingEffects.push({ hook, fn, deps, prevCleanup: hook.cleanup })
      }
    }
  }

  function fetchMock(url, init = {}) {
    const signal = init.signal
    if (signal !== undefined && !(signal instanceof AbortSignal)) {
      throw new TypeError("Failed to read the 'signal' property: not an AbortSignal")
    }
    const call = { url: String(url), init, signal: signal || null, aborted: false, settled: false, body: init.body }
    const promise = new Promise((resolve, reject) => {
      call.resolve = (value) => { if (!call.settled) { call.settled = true; resolve(value) } }
      call.reject = (error) => { if (!call.settled) { call.settled = true; reject(error) } }
    })
    if (signal) {
      signal.addEventListener('abort', () => {
        call.aborted = true
        call.reject(Object.assign(new Error('The operation was aborted'), { name: 'AbortError' }))
      }, { once: true })
    }
    calls.push(call)
    return promise
  }

  const sandbox = {
    window,
    document,
    location: { hash: '' },
    navigator: overrides.navigator ? Object.assign({ clipboard: { writeText: () => Promise.resolve() } }, overrides.navigator) : { clipboard: { writeText: () => Promise.resolve() } },
    AbortController,
    AbortSignal,
    fetch: fetchMock,
    setTimeout: fakeSetTimeout,
    clearTimeout: fakeClearTimeout,
    setInterval: fakeSetInterval,
    clearInterval: fakeClearInterval
  }
  vm.createContext(sandbox)
  vm.runInContext(clientSource, sandbox)
  if (!factory) throw new Error('client.js did not call __ModuleLoader__.load')
  const mod = factory((id) => { if (id === 'react') return ReactShim; throw new Error('unexpected require: ' + id) })

  function mount(Component) {
    const inst = { Component, hooks: [], hookIndex: 0, pendingEffects: [], unmounted: false, renders: 0, output: null }
    mounted.add(inst)
    scheduleRender(inst)
    return {
      inst,
      output: () => inst.output,
      renders: () => inst.renders,
      unmount() {
        if (inst.unmounted) return
        inst.unmounted = true
        for (const hook of inst.hooks) {
          if (hook && typeof hook.cleanup === 'function') { hook.cleanup(); hook.cleanup = undefined }
        }
        mounted.delete(inst)
      }
    }
  }

  function applyPlugin(targetMod) {
    const components = new Map()
    const disposers = []
    const releases = []
    targetMod.apply({
      slots: {
        inject(_name, generator) {
          const it = generator()
          let step = it.next()
          while (!step.done) { releases.push(step.value); step = it.next() }
        },
        register(spec, Component) {
          components.set(spec.id, Component)
          let callsCount = 0
          const dispose = () => {
            callsCount += 1
            if (components.get(spec.id) === Component) components.delete(spec.id)
          }
          dispose.calls = () => callsCount
          disposers.push(dispose)
          return dispose
        }
      }
    })
    return { components, disposers, releases }
  }

  async function flush() {
    for (let i = 0; i < 2; i += 1) await new Promise((resolve) => setImmediate(resolve))
  }

  function dispatchKey(init) {
    const event = { target: { tagName: 'BODY' }, ...init, defaultPrevented: false, preventDefault() { this.defaultPrevented = true } }
    for (const fn of [...(winListeners.get('keydown') || [])]) fn(event)
    return event
  }

  function tickIntervals() {
    for (const { fn } of [...intervals.values()]) fn()
  }

  function fireTimeouts(ms) {
    for (const [id, entry] of [...timeouts.entries()]) {
      if (entry.ms === ms) { timeouts.delete(id); entry.fn() }
    }
  }

  return {
    window,
    document,
    sandbox,
    mod,
    mount,
    applyPlugin,
    flush,
    dispatchKey,
    tickIntervals,
    fireTimeouts,
    calls,
    statusCalls: () => calls.filter((c) => c.url === '/zichuan/api/status'),
    buildCalls: () => calls.filter((c) => c.url === '/zichuan/api/build'),
    timeouts,
    intervals,
    keydownCount: () => (winListeners.get('keydown') || new Set()).size
  }
}

function walkNodes(node, visit) {
  if (node === null || node === undefined || typeof node === 'boolean') return
  if (Array.isArray(node)) { for (const item of node) walkNodes(item, visit); return }
  if (typeof node === 'string' || typeof node === 'number') return
  visit(node)
  if (node.props && node.props.children) walkNodes(node.props.children, visit)
}

function findNodes(root, pred) {
  const out = []
  walkNodes(root, (n) => { if (pred(n)) out.push(n) })
  return out
}

function textOf(node) {
  if (node === null || node === undefined || typeof node === 'boolean') return ''
  if (Array.isArray(node)) return node.map(textOf).join('')
  if (typeof node === 'string' || typeof node === 'number') return String(node)
  return textOf(node.props && node.props.children)
}

function getBuildButtons(h, mounted) {
  const commands = new Set(['pnpm run build', 'pnpm test', 'node -v', '运行中…'])
  return findNodes(mounted.output(), (n) => n.type === 'button' && n.props.className === 'zc-btn' && commands.has(textOf(n)))
}

async function bootOpenPanel(clientSource, initialStatus = { httpBuild: true, node: 'v22', diskFreeGb: { sdcard: 5 }, memFreeGb: 2, uptimeSec: 10 }, settle = true) {
  const h = createClientHarness(clientSource)
  const app = h.applyPlugin(h.mod)
  const mounted = h.mount(app.components.get('zichuan-suite:panel'))
  h.dispatchKey({ key: 'z', altKey: true, target: { tagName: 'BODY' } })
  if (settle) {
    for (const call of h.statusCalls()) call.resolve({ ok: true, status: 200, json: async () => initialStatus })
    await h.flush()
  }
  return { h, app, mounted }
}

test('client SEATS disposer releases seat for re-registration and avoids duplicate apply', async () => {
  const source = await readFile(new URL('../lib/client.js', import.meta.url), 'utf8')
  const h = createClientHarness(source)
  const first = h.applyPlugin(h.mod)
  assert.equal(first.components.size, 3)
  assert.equal(first.releases.length, 3)
  assert.equal(Object.keys(h.window.__ZICHUAN_SEATS__).length, 3)

  // A second module instance (fresh closure, shared window SEATS) must not double-register while alive.
  const h2 = createClientHarness(source, h.window.__ZICHUAN_SEATS__)
  const second = h2.applyPlugin(h2.mod)
  assert.equal(second.components.size, 0, 'seat_double_apply_no_duplicate')
  assert.equal(second.releases.length, 0)

  // Dispose all 3 seats -> SEATS keys removed and underlying disposers called once.
  for (const release of first.releases) { release(); release() }
  assert.equal(first.components.size, 0)
  assert.equal(Object.keys(h.window.__ZICHUAN_SEATS__).length, 0)
  for (const d of first.disposers) assert.equal(d.calls(), 1, 'disposer idempotent')

  // Re-apply the second module instance after dispose registers all 3 seats again.
  const third = h2.applyPlugin(h2.mod)
  assert.equal(third.components.size, 3, 'seat_dispose_then_reapply_reregisters')
  assert.equal(third.releases.length, 3)
  for (const release of third.releases) release()
})

test('client polls every 15s after success, dedupes in-flight status requests and recovers from errors', async () => {
  const source = await readFile(new URL('../lib/client.js', import.meta.url), 'utf8')
  const h = createClientHarness(source)
  const app = h.applyPlugin(h.mod)
  const mounted = h.mount(app.components.get('zichuan-suite:panel'))
  assert.equal(h.intervals.size, 0)

  h.dispatchKey({ key: 'z', altKey: true, target: { tagName: 'BODY' } })
  assert.equal(h.intervals.size, 1)
  assert.equal(h.statusCalls().length, 1, 'initial open issues a single deduplicated status request')

  // Overlapping ticks while request 1 is still pending must not start concurrent fetches.
  h.tickIntervals()
  h.tickIntervals()
  assert.equal(h.statusCalls().length, 1, 'refresh_status_no_concurrent_overlap')
  assert.equal(h.statusCalls()[0].signal instanceof AbortSignal, true)

  // 503 response shows server status error; buttons stay disabled.
  h.statusCalls()[0].resolve({ ok: false, status: 503, json: async () => ({ ok: false, message: 'down' }) })
  await h.flush()
  assert.match(textOf(mounted.output()), /status HTTP 503/)
  for (const btn of getBuildButtons(h, mounted)) assert.equal(btn.props.disabled, true)

  // Next interval tick recovers on 200 (panel_recovers_after_initial_failure).
  h.tickIntervals()
  assert.equal(h.statusCalls().length, 2)
  h.statusCalls()[1].resolve({ ok: true, status: 200, json: async () => ({ httpBuild: true, node: 'v22.1', diskFreeGb: { sdcard: 8.5 }, memFreeGb: 2, uptimeSec: 90 }) })
  await h.flush()
  assert.match(textOf(mounted.output()), /v22\.1/)
  assert.doesNotMatch(textOf(mounted.output()), /status HTTP 503/)

  // Continued polling while open even after success (panel_polls_while_open_after_success).
  h.tickIntervals()
  assert.equal(h.statusCalls().length, 3)
  h.statusCalls()[2].resolve({ ok: true, status: 200, json: async () => ({ httpBuild: true, node: 'v22.2', diskFreeGb: { sdcard: 8.4 }, memFreeGb: 2, uptimeSec: 105 }) })
  await h.flush()
  assert.match(textOf(mounted.output()), /v22\.2/)

  // Close via Escape stops interval, aborts in-flight requests and leaves no timers.
  h.tickIntervals()
  assert.equal(h.statusCalls().length, 4)
  h.dispatchKey({ key: 'Escape', target: { tagName: 'BODY' } })
  assert.equal(h.intervals.size, 0)
  assert.equal(h.statusCalls()[3].aborted, true)
  await h.flush()
  assert.equal(h.timeouts.size, 0)

  mounted.unmount()
  assert.equal(h.keydownCount(), 0, 'keydown listener removed on unmount')
  assert.equal(h.intervals.size, 0)
  assert.equal(h.timeouts.size, 0)
})

test('client build buttons require known httpBuild=true and surface 429 and invalid JSON messages', async () => {
  const source = await readFile(new URL('../lib/client.js', import.meta.url), 'utf8')
  const { h, mounted } = await bootOpenPanel(source, undefined, false)

  // Status not loaded yet: disabled + aria-disabled + programmatic onClick still blocked.
  assert.equal(h.statusCalls().length, 1)
  let buttons = getBuildButtons(h, mounted)
  assert.equal(buttons.length, 3)
  for (const btn of buttons) {
    assert.equal(btn.props.disabled, true, 'build_buttons_disabled_until_status_known')
    assert.equal(btn.props['aria-disabled'], 'true')
    btn.props.onClick()
  }
  await h.flush()
  assert.equal(h.buildCalls().length, 0, 'no POST before status known')

  // httpBuild=false: disabled and non-clickable.
  h.statusCalls()[0].resolve({ ok: true, status: 200, json: async () => ({ httpBuild: false, node: 'v22' }) })
  await h.flush()
  buttons = getBuildButtons(h, mounted)
  for (const btn of buttons) {
    assert.equal(btn.props.disabled, true, 'build_buttons_disabled_when_http_build_false')
    assert.equal(btn.props['aria-disabled'], 'true')
    btn.props.onClick()
  }
  await h.flush()
  assert.equal(h.buildCalls().length, 0)

  // Refresh via ↻ button (arrow function, not passing click event as signal) recovers to httpBuild=true.
  const refreshBtn = findNodes(mounted.output(), (n) => n.type === 'button' && n.props.title === '刷新状态')[0]
  refreshBtn.props.onClick()
  assert.equal(h.statusCalls().length, 2)
  h.statusCalls()[1].resolve({ ok: true, status: 200, json: async () => ({ httpBuild: true, node: 'v22' }) })
  await h.flush()
  buttons = getBuildButtons(h, mounted)
  for (const btn of buttons) {
    assert.equal(btn.props.disabled, false)
    assert.equal(btn.props['aria-disabled'], 'false')
  }

  // 429 response displays server message and releases busy.
  buttons[0].props.onClick()
  assert.equal(h.buildCalls().length, 1)
  assert.equal(getBuildButtons(h, mounted).every((b) => b.props.disabled), true, 'busy disables buttons while running')
  h.buildCalls()[0].resolve({ ok: false, status: 429, json: async () => ({ ok: false, error: 'build_busy', message: '另一个构建还在运行' }) })
  await h.flush()
  assert.match(textOf(mounted.output()), /另一个构建还在运行/)
  assert.equal(getBuildButtons(h, mounted).every((b) => !b.props.disabled), true, 'busy released after 429')

  // Invalid JSON response is reported cleanly, not raw SyntaxError.
  getBuildButtons(h, mounted)[1].props.onClick()
  h.buildCalls()[1].resolve({ ok: true, status: 200, json: async () => { throw new SyntaxError('Unexpected token <') } })
  await h.flush()
  assert.match(textOf(mounted.output()), /invalid JSON response \(HTTP 200\)/)
  assert.doesNotMatch(textOf(mounted.output()), /Unexpected token </)

  mounted.unmount()
  assert.equal(h.timeouts.size, 0)
})

test('client malformed status shapes including diskFreeGb=null never crash panel rendering', async () => {
  const source = await readFile(new URL('../lib/client.js', import.meta.url), 'utf8')
  for (const bad of [null, [], 'text', { httpBuild: 'yes' }, { diskFreeGb: null }, { diskFreeGb: { sdcard: null } }]) {
    const { h, mounted } = await bootOpenPanel(source, bad)
    assert.ok(mounted.output(), 'panel rendered without throwing for ' + JSON.stringify(bad))
    assert.match(textOf(mounted.output()), /invalid status response/)
    assert.equal(getBuildButtons(h, mounted).every((b) => b.props.disabled), true)
    mounted.unmount()
    assert.equal(h.timeouts.size, 0)
  }
})

test('client status and build requests time out on the client and release busy without timer leaks', async () => {
  const source = await readFile(new URL('../lib/client.js', import.meta.url), 'utf8')
  const { h, mounted } = await bootOpenPanel(source, undefined, false)

  // 1) Status request hangs -> 10s client timeout aborts and surfaces error, timer cleared.
  assert.equal(h.statusCalls().length, 1)
  assert.ok([...h.timeouts.values()].some((t) => t.ms === 10000))
  h.fireTimeouts(10000)
  await h.flush()
  assert.equal(h.statusCalls()[0].aborted, true)
  assert.match(textOf(mounted.output()), /status request timed out/)
  assert.equal([...h.timeouts.values()].some((t) => t.ms === 10000), false)

  // Recover via next poll.
  h.tickIntervals()
  h.statusCalls()[1].resolve({ ok: true, status: 200, json: async () => ({ httpBuild: true, node: 'v22' }) })
  await h.flush()
  assert.equal(getBuildButtons(h, mounted).every((b) => !b.props.disabled), true)

  // 2) Build hangs -> 546s client timeout aborts, releases busy, allows retry.
  getBuildButtons(h, mounted)[2].props.onClick()
  assert.equal(h.buildCalls().length, 1)
  assert.ok([...h.timeouts.values()].some((t) => t.ms === 546000))
  h.fireTimeouts(546000)
  await h.flush()
  assert.equal(h.buildCalls()[0].aborted, true)
  assert.match(textOf(mounted.output()), /已取消（客户端超时）/)
  assert.equal(getBuildButtons(h, mounted).every((b) => !b.props.disabled), true, 'build_fetch_hang_releases_busy_on_client_timeout')
  assert.equal([...h.timeouts.values()].some((t) => t.ms === 546000), false)

  getBuildButtons(h, mounted)[2].props.onClick()
  assert.equal(h.buildCalls().length, 2, 'new build can start after client timeout')
  h.buildCalls()[1].resolve({ ok: true, status: 200, json: async () => ({ ok: true, exitCode: 0, durationMs: 4, output: 'v22.23.2' }) })
  await h.flush()
  assert.match(textOf(mounted.output()), /PASS · exit 0/)

  mounted.unmount()
  assert.equal(h.timeouts.size, 0)
})

test('client Alt+Z ignores editable targets and Escape only closes an open panel', async () => {
  const source = await readFile(new URL('../lib/client.js', import.meta.url), 'utf8')
  const h = createClientHarness(source)
  const app = h.applyPlugin(h.mod)
  const mounted = h.mount(app.components.get('zichuan-suite:panel'))
  assert.equal(mounted.output(), null, 'panel initially closed')
  assert.equal(h.keydownCount(), 1)

  for (const target of [{ tagName: 'INPUT' }, { tagName: 'TEXTAREA' }, { tagName: 'SELECT' }, { tagName: 'DIV', isContentEditable: true }]) {
    h.dispatchKey({ key: 'z', altKey: true, target })
    assert.equal(mounted.output(), null, 'alt_z_ignored_inside_composer for ' + target.tagName)
  }

  // Escape while closed must not patch store or cause renders.
  const beforeRenders = mounted.renders()
  h.dispatchKey({ key: 'Escape', target: { tagName: 'BODY' } })
  assert.equal(mounted.renders(), beforeRenders, 'escape_closes_only_when_open: closed state untouched')
  assert.equal(mounted.output(), null)

  const openEvent = h.dispatchKey({ key: 'z', altKey: true, target: { tagName: 'DIV' } })
  assert.equal(openEvent.defaultPrevented, true)
  assert.ok(mounted.output(), 'panel opens on non-editable Alt+Z')

  h.dispatchKey({ key: 'Escape', target: { tagName: 'INPUT' } })
  assert.equal(mounted.output(), null, 'Escape closes open dialog even from inside dialog input')

  mounted.unmount()
  assert.equal(h.keydownCount(), 0)
  assert.equal(h.timeouts.size, 0)
  assert.equal(h.intervals.size, 0)
})


/* ---------------------------------------------------------------------------
 * ZA-P0-PR4A-REVIEW-FIX-001: hard-link fallback, clipboard fallback, timeout bounds
 * ------------------------------------------------------------------------- */

test('fix1: hard link success path stays atomic via link() and unchanged return shape', async (t) => {
  const { deliver } = await fixture(t)
  let linkCalls = 0
  const fsOps = {
    link: async (a, b) => { linkCalls += 1; return link(a, b) }
  }
  // Use real fs link imported indirectly via fs/promises to wrap cleanly.
  const { link: realLink } = await import('node:fs/promises')
  fsOps.link = async (a, b) => { linkCalls += 1; return realLink(a, b) }
  const result = await deliverFile({ deliverDir: deliver, name: 'atomic.txt', text: 'atomic content', fsOps })
  assert.equal(linkCalls, 1)
  assert.deepEqual(Object.keys(result).sort(), ['bytes', 'message', 'ok', 'path'])
  assert.equal(result.message, '')
  assert.equal(result.bytes, Buffer.byteLength('atomic content'))
  assert.equal(await readFile(result.path, 'utf8'), 'atomic content')
  assert.deepEqual(await readdir(deliver), ['atomic.txt'])
})

test('fix1: link() EACCES triggers safe O_EXCL fallback (text and sourcePath), bytes exact, temp cleaned', async (t) => {
  const { deliver, root } = await fixture(t)
  const fsOps = { link: async () => { const e = new Error('denied'); e.code = 'EACCES'; throw e } }
  const text = '文本内容 '.repeat(500)
  const r1 = await deliverFile({ deliverDir: deliver, name: 'fallback-text.txt', text, fsOps })
  assert.equal(r1.ok, true)
  assert.equal(r1.bytes, Buffer.byteLength(text))
  assert.equal(await readFile(r1.path, 'utf8'), text)
  assert.match(r1.message, /EACCES/)
  assert.match(r1.message, /non-atomic visibility/)

  const binary = Buffer.alloc(190 * 1024, 0)
  for (let i = 0; i < binary.length; i += 1) binary[i] = (i * 37) & 255
  const src = join(root, 'blob.bin')
  await writeFile(src, binary)
  const r2 = await deliverFile({ deliverDir: deliver, name: 'fallback-src.bin', sourcePath: src, fsOps })
  assert.equal(r2.ok, true)
  assert.equal(r2.bytes, binary.length)
  assert.deepEqual(await readFile(r2.path), binary, 'returned bytes matches final content byte-for-byte')
  assert.deepEqual((await readdir(deliver)).sort(), ['fallback-src.bin', 'fallback-text.txt'], 'no staged .tmp or partial leftovers')
})

test('fix1: link() EPERM / ENOTSUP / EXDEV / EMLINK take explicit safe fallback; other errno does not', async (t) => {
  for (const code of ['EPERM', 'ENOTSUP', 'EXDEV', 'EMLINK']) {
    const { deliver } = await fixture(t)
    const fsOps = { link: async () => { const e = new Error(code); e.code = code; throw e } }
    const r = await deliverFile({ deliverDir: deliver, name: 'f.txt', text: 'data-' + code, fsOps })
    assert.equal(r.ok, true, code)
    assert.equal(r.bytes, Buffer.byteLength('data-' + code))
    assert.match(r.message, new RegExp(code))
    assert.equal(await readFile(r.path, 'utf8'), 'data-' + code)
  }
  const { deliver: d2 } = await fixture(t)
  const fsOpsOther = { link: async () => { const e = new Error('io'); e.code = 'EIO'; throw e } }
  await assert.rejects(deliverFile({ deliverDir: d2, name: 'no-fb.txt', text: 'x', fsOps: fsOpsOther }))
  assert.deepEqual(await readdir(d2), [], 'non-fallback link error cleaned staged temp')
})

test('fix1: fallback never overwrites existing target even when link() fails with EACCES', async (t) => {
  const { deliver } = await fixture(t)
  await writeFile(join(deliver, 'existing.txt'), 'ORIGINAL-CONTENT')
  const fsOps = { link: async () => { const e = new Error('perm'); e.code = 'EACCES'; throw e } }
  await assert.rejects(
    deliverFile({ deliverDir: deliver, name: 'existing.txt', text: 'ATTACK-REPLACEMENT', fsOps }),
    (e) => e.code === 'EEXIST'
  )
  assert.equal(await readFile(join(deliver, 'existing.txt'), 'utf8'), 'ORIGINAL-CONTENT')
  assert.deepEqual(await readdir(deliver), ['existing.txt'], 'failed O_EXCL fallback leaves zero temp/partial files')

  // Also non-fallback EEXIST from link is propagated without touching existing target.
  const fsOpsEexist = { link: async () => { const e = new Error('exists'); e.code = 'EEXIST'; throw e } }
  await assert.rejects(deliverFile({ deliverDir: deliver, name: 'existing.txt', text: 'x', fsOps: fsOpsEexist }))
  assert.equal(await readFile(join(deliver, 'existing.txt'), 'utf8'), 'ORIGINAL-CONTENT')
  assert.deepEqual(await readdir(deliver), ['existing.txt'])
})

test('fix1: concurrent fallback deliveries of same target never mix content and clean all temps', async (t) => {
  const { deliver } = await fixture(t)
  const fsOps = { link: async () => { const e = new Error('selinux'); e.code = 'EACCES'; throw e } }
  const inputs = ['A', 'B', 'C', 'D', 'E', 'F', 'G', 'H'].map((ch) => ch.repeat(200 * 1024))
  const results = await Promise.allSettled(inputs.map((text, i) =>
    deliverFile({ deliverDir: deliver, name: 'shared-fallback.txt', text: i === 0 ? text : text + '.', fsOps })
  ))
  const fulfilled = results.filter((r) => r.status === 'fulfilled')
  assert.equal(fulfilled.length, 1, 'exactly one exclusive creator wins O_EXCL')
  assert.ok(fulfilled[0].value.bytes > 0)
  const content = await readFile(join(deliver, 'shared-fallback.txt'), 'utf8')
  assert.ok(inputs.some((expected) => content === expected || content === expected + '.'), 'content is one complete unmixed payload')
  assert.deepEqual(await readdir(deliver), ['shared-fallback.txt'], 'only committed winner file remains, zero .tmp/partials')
})

test('fix1/rf2: cancel during fallback copy closes handles, removes .tmp staging and retains partial target (never path-unlinked)', async (t) => {
  const { deliver } = await fixture(t)
  const controller = new AbortController()
  const handles = []
  const fsOps = {
    link: async () => { const e = new Error('denied'); e.code = 'EACCES'; throw e },
    open: async (p, flags, mode) => {
      const handle = await open(p, flags, mode)
      handles.push(handle)
      if (String(p).endsWith('cancel-part.txt')) {
        const origWrite = handle.write.bind(handle)
        let calls = 0
        handle.write = async (...args) => {
          const res = await origWrite(...args)
          calls += 1
          if (calls === 1) controller.abort()
          return res
        }
      }
      return handle
    }
  }
  const bigText = 'x'.repeat(300 * 1024)
  await assert.rejects(
    deliverFile({ deliverDir: deliver, name: 'cancel-part.txt', text: bigText, signal: controller.signal, fsOps }),
    (e) => e.name === 'AbortError' && e.partialTargetRetained === true && e.retainedTargetPath === join(deliver, 'cancel-part.txt')
  )
  for (const h of handles) assert.equal(h.fd, -1, 'every opened file handle must be closed')
  assert.deepEqual(await readdir(deliver), ['cancel-part.txt'], 'staged .tmp removed; partial target retained explicitly (no path unlink)')
  assert.ok((await readFile(join(deliver, 'cancel-part.txt'), 'utf8')).length < bigText.length, 'retained file is the incomplete payload')
  // A retry must still fail closed with EEXIST and never overwrite the retained file.
  await assert.rejects(deliverFile({ deliverDir: deliver, name: 'cancel-part.txt', text: 'retry', fsOps }), (e) => e.code === 'EEXIST')
  assert.ok((await readFile(join(deliver, 'cancel-part.txt'), 'utf8')).length < bigText.length)
})

test('fix1: inode mismatch guard never deletes a foreign replacement file after fallback failure', async (t) => {
  const { deliver } = await fixture(t)
  const finalDiskPath = join(deliver, 'swap.txt')
  const controller = new AbortController()
  const fsOps = {
    link: async () => { const e = new Error('denied'); e.code = 'EPERM'; throw e },
    open: async (p, flags, mode) => {
      const handle = await open(p, flags, mode)
      if (String(p).endsWith('/swap.txt')) {
        const origWrite = handle.write.bind(handle)
        handle.write = async (...args) => {
          const res = await origWrite(...args)
          // Simulate another process replacing our target entry with its own file.
          await rm(finalDiskPath, { force: true })
          await writeFile(finalDiskPath, 'FOREIGN-REPLACEMENT-FILE')
          controller.abort()
          return res
        }
      }
      return handle
    }
  }
  await assert.rejects(
    deliverFile({ deliverDir: deliver, name: 'swap.txt', text: 'our-payload', signal: controller.signal, fsOps })
  )
  assert.equal(await readFile(finalDiskPath, 'utf8'), 'FOREIGN-REPLACEMENT-FILE', 'foreign replacement file preserved, never unlinked')
  assert.deepEqual(await readdir(deliver), ['swap.txt'], 'only our staged temp cleaned, foreign file intact')
})

test('fix2: clipboard execCommand success inserts directly with no clipboard call', async () => {
  const source = await readFile(new URL('../lib/client.js', import.meta.url), 'utf8')
  let execCalls = 0
  let clipWrites = 0
  const fakeEl = { tagName: 'DIV', isContentEditable: true, getAttribute: () => 'true', getBoundingClientRect: () => ({ width: 300, height: 40, bottom: 100 }), focus() {} }
  const { h, mounted } = await bootOpenPanel(source)
  h.document.querySelectorAll = () => [fakeEl]
  h.document.createRange = () => ({ selectNodeContents() {}, collapse() {} })
  h.document.execCommand = (cmd) => { if (cmd === 'insertText') execCalls += 1; return true }
  h.sandbox.navigator.clipboard = { writeText: async () => { clipWrites += 1 } }
  const card = findNodes(mounted.output(), (n) => n.type === 'button' && n.props.className === 'zc-card')[0]
  card.props.onClick()
  await h.flush()
  assert.equal(execCalls, 1)
  assert.equal(clipWrites, 0)
  assert.doesNotMatch(textOf(mounted.output()), /已复制到剪贴板/)
  mounted.unmount()
})

test('fix2: execCommand fails and Clipboard resolves -> real success toast, no fallback text', async () => {
  const source = await readFile(new URL('../lib/client.js', import.meta.url), 'utf8')
  const written = []
  const { h, mounted } = await bootOpenPanel(source)
  h.document.querySelectorAll = () => [] // force clipboard path
  h.sandbox.navigator.clipboard = { writeText: async (text) => { written.push(text) } }
  const card = findNodes(mounted.output(), (n) => n.type === 'button' && n.props.className === 'zc-card')[0]
  card.props.onClick()
  await h.flush()
  assert.equal(written.length, 1)
  assert.match(written[0], /在这个仓库里实现下面这个功能/)
  assert.match(textOf(mounted.output()), /已复制到剪贴板/)
  assert.equal(findNodes(mounted.output(), (n) => n.props && n.props['data-testid'] === 'copy-fallback-text').length, 0)
  mounted.unmount()
})

test('fix2: execCommand fails and Clipboard rejects -> full selectable read-only template, no fake success, clean on switch/close', async () => {
  const source = await readFile(new URL('../lib/client.js', import.meta.url), 'utf8')
  const { h, mounted } = await bootOpenPanel(source)
  h.document.querySelectorAll = () => []
  h.sandbox.navigator.clipboard = { writeText: () => Promise.reject(new Error('clipboard permission denied')) }
  const cards = findNodes(mounted.output(), (n) => n.type === 'button' && n.props.className === 'zc-card')
  const firstTpl = '在这个仓库里实现下面这个功能。先读相关文件确认现有结构与约定，再改代码，最后用 zichuan_build 跑一次构建或测试验证，把结果贴回来。\n功能：<在这里写需求>'
  const secondTpl = '复现并修复这个 bug。先确认根因（不要猜），再改，然后用 zichuan_build 跑测试回归，最后说明改了哪几处。\n现象：<报错原文 / 复现步骤>'

  cards[0].props.onClick()
  await h.flush()
  let ta = findNodes(mounted.output(), (n) => n.type === 'textarea')[0]
  assert.ok(ta, 'read-only fallback textarea rendered')
  assert.equal(ta.props.readOnly, true)
  assert.equal(ta.props.value, firstTpl, 'complete template body shown, not truncated')
  assert.match(textOf(mounted.output()), /手动全选复制/)
  assert.doesNotMatch(textOf(mounted.output()), /已复制/, 'never shows fake copied-success message')
  let selected = false
  ta.props.onClick({ currentTarget: { select() { selected = true } } })
  assert.equal(selected, true, 'tap handler selects text for manual copy')

  // Switching templates updates fallback content immediately (after async clipboard rejection).
  cards[1].props.onClick()
  await h.flush()
  ta = findNodes(mounted.output(), (n) => n.type === 'textarea')[0]
  assert.equal(ta.props.value, secondTpl, 'fallback content switched to new template')

  // Closing via Escape clears fallback so reopening does not show stale text.
  h.dispatchKey({ key: 'Escape' })
  assert.equal(findNodes(mounted.output(), (n) => n.type === 'textarea').length, 0)
  h.dispatchKey({ key: 'z', altKey: true, target: { tagName: 'BODY' } })
  for (const c of h.statusCalls()) if (!c.settled) c.resolve({ ok: true, status: 200, json: async () => ({ httpBuild: true }) })
  await h.flush()
  assert.equal(findNodes(mounted.output(), (n) => n.type === 'textarea').length, 0, 'fallback cleared after close+reopen')
  mounted.unmount()
  assert.equal(h.timeouts.size, 0)
  assert.equal(h.intervals.size, 0)
})

test('fix2: Clipboard API missing still provides read-only full template fallback without fake success', async () => {
  const source = await readFile(new URL('../lib/client.js', import.meta.url), 'utf8')
  const { h, mounted } = await bootOpenPanel(source)
  h.document.querySelectorAll = () => []
  h.sandbox.navigator.clipboard = undefined
  const card = findNodes(mounted.output(), (n) => n.type === 'button' && n.props.className === 'zc-card')[0]
  card.props.onClick()
  await h.flush()
  const ta = findNodes(mounted.output(), (n) => n.type === 'textarea')[0]
  assert.ok(ta)
  assert.equal(ta.props.readOnly, true)
  assert.equal(typeof ta.props.value, 'string')
  assert.ok(ta.props.value.length > 40)
  assert.doesNotMatch(textOf(mounted.output()), /已复制/)
  // Close button also clears fallback.
  const closeBtn = findNodes(mounted.output(), (n) => n.type === 'button' && n.props.title === '关闭')[0]
  closeBtn.props.onClick()
  assert.equal(findNodes(mounted.output(), (n) => n.type === 'textarea').length, 0)
  mounted.unmount()
})

test('rf2: normalizeMaxTimeoutMs config layer accepts 1000..900000 (including 900000) and safely normalizes invalid values', () => {
  for (const v of [1000, 1001, 300000, 540000, 600000, 600001, 750000, 899999, 900000]) {
    assert.equal(normalizeMaxTimeoutMs(v), v, 'valid config integer preserved: ' + v)
  }
  assert.equal(normalizeMaxTimeoutMs(undefined), 900000, 'default config ceiling remains 900000')
  for (const v of [900001, 999999999, 1e12]) {
    assert.equal(normalizeMaxTimeoutMs(v), 900000, 'oversized config bounded at 900000: ' + v)
  }
  for (const v of [-1000, -1, 0, 1, 999, 1000.5, 0.5, NaN, Infinity, -Infinity, null, '5000', true, false, {}, []]) {
    const got = normalizeMaxTimeoutMs(v)
    assert.equal(got, 900000, 'invalid config safely falls back to 900000 default for ' + String(v))
    assert.ok(Number.isInteger(got) && got >= 1000 && got <= 900000)
  }
})

test('rf2: model-side zichuan_build keeps 900000 config ceiling and per-call defaults/schema; HTTP keeps independent 600000 cap', async (t) => {
  // Model-side production resolver (used directly by index.js zichuan_build.execute).
  const configCeiling = normalizeMaxTimeoutMs(900000)
  assert.equal(resolveModelTimeoutMs(900000, configCeiling), 900000, 'model-side 900000 capability is NOT compressed')
  assert.equal(resolveModelTimeoutMs(850000, configCeiling), 850000)
  assert.equal(resolveModelTimeoutMs(950000, configCeiling), 900000)
  assert.equal(resolveModelTimeoutMs(undefined, configCeiling), 600000, 'per-call default remains 600000 (default invocation unchanged)')
  assert.equal(resolveModelTimeoutMs(1000, normalizeMaxTimeoutMs(1000)), 1000)
  assert.equal(resolveModelTimeoutMs(5000, normalizeMaxTimeoutMs(1000)), 1000)

  // Static contract check on index.js: schema, default 900000, shell contract and resolver wiring.
  const indexSrc = await readFile(new URL('../lib/index.js', import.meta.url), 'utf8')
  assert.match(indexSrc, /maxTimeoutMs: z\.number\(\)\.default\(900000\)/)
  assert.match(indexSrc, /resolveModelTimeoutMs\(args\.timeoutMs, settings\.maxTimeoutMs\)/)
  assert.match(indexSrc, /command: \{ type: 'string', required: true, description: 'Shell command line/)
  assert.match(indexSrc, /timeoutMs: \{ type: 'number', description: 'Wall-clock timeout in milliseconds\. Default 600000 \(10 min\)\.' \}/)
  assert.match(indexSrc, /spawn\('\/bin\/bash', \['-lc', command\]/)

  const { project } = await fixture(t)
  // validateHttpBuildRequest hard cap is 600000 even when passed config 900000.
  await assert.rejects(validateHttpBuildRequest({ operation: 'build', timeoutMs: 600001 }, project, 900000), (e) => e.status === 400)
  assert.equal((await validateHttpBuildRequest({ operation: 'build', timeoutMs: 600000 }, project, 900000)).timeoutMs, 600000)
  assert.equal((await validateHttpBuildRequest({ operation: 'build', timeoutMs: 1000 }, project, 900000)).timeoutMs, 1000)
  await assert.rejects(validateHttpBuildRequest({ operation: 'build', timeoutMs: 999 }, project, 900000), (e) => e.status === 400)

  // End-to-end HTTP handler with settings.maxTimeoutMs=900000: 600001 -> 400 without spawning; 600000 -> runs with 600000.
  const seenTimeouts = []
  const base = await startHost(t, createHttpBuildHandler({
    projectRoot: project,
    maxTimeoutMs: 900000,
    runProcess: async (op) => { seenTimeouts.push(op.timeoutMs); return { code: 0, timedOut: false, aborted: false, durationMs: 1, output: 'ok' } }
  }))
  const over = await fetch(base + '/zichuan/api/build', {
    method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ operation: 'build', timeoutMs: 600001 })
  })
  assert.equal(over.status, 400)
  assert.equal((await over.json()).error, 'invalid_request')
  assert.deepEqual(seenTimeouts, [], '600001 never reaches process runner')

  const exact = await fetch(base + '/zichuan/api/build', {
    method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ operation: 'build', timeoutMs: 600000 })
  })
  assert.equal(exact.status, 200)
  assert.deepEqual(seenTimeouts, [600000], 'HTTP process runner never receives more than 600000ms')

  // Normal default config keeps client 540000ms request and 546000ms client timeout working.
  const clientSrc = await readFile(new URL('../lib/client.js', import.meta.url), 'utf8')
  assert.match(clientSrc, /timeoutMs: 540000/)
  assert.match(clientSrc, /BUILD_CLIENT_TIMEOUT_MS = 546000/)
  const validatedDefault = await validateHttpBuildRequest({ operation: 'build', timeoutMs: 540000 }, project, normalizeMaxTimeoutMs(undefined))
  assert.equal(validatedDefault.timeoutMs, 540000, 'default config still allows HTTP client 540000 request (under 600000 cap)')
})

/* ---------------------------------------------------------------------------
 * ZA-P0-PR4A-REVIEW-FIX-002 deterministic race & deferred lifecycle tests
 * ------------------------------------------------------------------------- */

function deferred() {
  let resolve
  let reject
  const promise = new Promise((res, rej) => { resolve = res; reject = rej })
  return { promise, resolve, reject }
}

test('rf2 P1: deterministic TOCTOU race — external rename replacement during paused failure cleanup is NEVER deleted', async (t) => {
  // Pause at beforeFailureCleanup AFTER our O_EXCL inode was recorded (ownedStat) and
  // verified to still match finalPath; atomically rename a foreign file over finalPath;
  // then resume cleanup. No sleep or probabilistic timing is used.
  const { deliver } = await fixture(t)
  const finalDiskPath = join(deliver, 'race.txt')
  const controller = new AbortController()

  for (const mode of ['stat', 'write', 'sync', 'abort', 'close']) {
    await t.test('race mode=' + mode, async (subT) => {
      const caseDir = join(deliver, mode)
      await mkdir(caseDir)
      const targetDisk = join(caseDir, 'out.txt')
      const foreignSource = join(caseDir, 'foreign-src.txt')
      await writeFile(foreignSource, 'FOREIGN-ATOMIC-REPLACEMENT-' + mode)

      const handles = []
      let ownedStatSeen = null
      const cleanupPaused = deferred()
      const resumeCleanup = deferred()
      const failWrite = mode === 'write'
      const failSync = mode === 'sync'
      const failStat = mode === 'stat'
      const failClose = mode === 'close'
      const ctrl = mode === 'abort' ? new AbortController() : controller

      const fsOps = {
        link: async () => { const e = new Error('selinux link denied'); e.code = 'EACCES'; throw e },
        open: async (p, flags, m) => {
          const handle = await open(p, flags, m)
          handles.push(handle)
          if (String(p).endsWith('/out.txt')) {
            const origStat = handle.stat.bind(handle)
            let statCalls = 0
            handle.stat = async () => {
              statCalls += 1
              if (failStat && statCalls === 1) throw Object.assign(new Error('injected initial stat failure'), { code: 'EIO' })
              return origStat()
            }
            const origWrite = handle.write.bind(handle)
            handle.write = async (...args) => {
              const r = await origWrite(...args)
              if (failWrite) throw Object.assign(new Error('injected write failure after partial write'), { code: 'ENOSPC' })
              return r
            }
            const origSync = handle.sync.bind(handle)
            handle.sync = async () => {
              if (failSync) throw Object.assign(new Error('injected fsync failure'), { code: 'EIO' })
              return origSync()
            }
            if (mode === 'abort') {
              handle.write = async (...args) => {
                const r = await origWrite(...args)
                ctrl.abort()
                return r
              }
            }
            if (failClose) {
              const origClose = handle.close.bind(handle)
              let closeCalls = 0
              handle.close = async () => {
                closeCalls += 1
                if (closeCalls === 1) {
                  // Simulate close(2) surfacing delayed writeback error after fd is closed.
                  await origClose()
                  throw Object.assign(new Error('injected close failure'), { code: 'EIO' })
                }
                return origClose()
              }
            }
          }
          return handle
        },
        beforeFailureCleanup: async ({ ownedStat }) => {
          // At entry, target path still points to OUR created inode (or stat failed before
          // we captured ownedStat — in failStat case ownedStat is null; verify inode only when available).
          if (ownedStat) {
            const before = await lstatPath(targetDisk)
            assert.equal(before.dev, ownedStat.dev)
            assert.equal(before.ino, ownedStat.ino, 'inode check confirmed target still belongs to this creation')
            ownedStatSeen = ownedStat
          }
          cleanupPaused.resolve()
          await resumeCleanup.promise
        }
      }
      const pendingDelivery = deliverFile({
        deliverDir: caseDir, name: 'out.txt', text: 'x'.repeat(256 * 1024), signal: ctrl.signal, fsOps
      })
      // Attach rejection handler immediately so a fast failure never triggers unhandled rejection.
      const settled = pendingDelivery.then((v) => ({ ok: true, v }), (e) => ({ ok: false, e }))
      if (failStat) {
        // Stat failure happens before hook can see ownedStat; still uses same paused hook.
      }
      await cleanupPaused.promise
      // Simulate another process atomically replacing finalPath with its own file via rename().
      await rename(foreignSource, targetDisk)
      resumeCleanup.resolve()
      const result = await settled
      assert.equal(result.ok, false, 'delivery must reject for mode=' + mode)
      if (mode === 'abort') assert.equal(result.e.name, 'AbortError')
      assert.equal(result.e.partialTargetRetained, true)
      assert.match(String(result.e.cleanupMessage), /partial target retained/)
      assert.equal(ownedStatSeen !== null, !failStat)

      assert.equal(await readFile(targetDisk, 'utf8'), 'FOREIGN-ATOMIC-REPLACEMENT-' + mode, 'external replacement file 100% preserved')
      for (const h of handles) assert.equal(h.fd, -1, 'no leaked FileHandle fd in mode=' + mode)
      assert.deepEqual(await readdir(caseDir), ['out.txt'], 'zero .tmp staging files left behind; only external replacement remains')
    })
  }
})

test('rf2 P1: dedicated targetHandle.stat() exception injection closes all handles, removes .tmp and retains empty partial target safely', async (t) => {
  const { deliver } = await fixture(t)
  const targetDisk = join(deliver, 'stat-fail.txt')
  const handles = []
  const fsOps = {
    link: async () => { const e = new Error('link denied'); e.code = 'EPERM'; throw e },
    open: async (p, flags, m) => {
      const handle = await open(p, flags, m)
      handles.push(handle)
      if (String(p).endsWith('/stat-fail.txt')) {
        handle.stat = async () => { throw Object.assign(new Error('injected targetHandle.stat() failure'), { code: 'EBADF' }) }
      }
      return handle
    }
  }
  await assert.rejects(
    deliverFile({ deliverDir: deliver, name: 'stat-fail.txt', text: 'never committed text', fsOps }),
    (e) => e.code === 'EBADF' && e.partialTargetRetained === true && e.retainedTargetPath === targetDisk
  )
  for (const h of handles) assert.equal(h.fd, -1)
  assert.deepEqual(await readdir(deliver), ['stat-fail.txt'], 'only O_EXCL-created target remains, zero .tmp files')
  assert.equal((await readFile(targetDisk, 'utf8')).length, 0, 'retained file is partial (empty, before write)')
})

test('rf2 P1: fallback failure never unlinks finalPath by path even without external replacement (retains partial, cleans temp, no fd leak)', async (t) => {
  const { deliver } = await fixture(t)
  const handles = []
  const fsOps = {
    link: async () => { const e = new Error('denied'); e.code = 'ENOTSUP'; throw e },
    open: async (p, flags, m) => {
      const handle = await open(p, flags, m)
      handles.push(handle)
      if (String(p).endsWith('/no-unlink.txt')) {
        handle.sync = async () => { throw new Error('disk full on sync') }
      }
      return handle
    }
  }
  await assert.rejects(deliverFile({ deliverDir: deliver, name: 'no-unlink.txt', text: 'partial-data', fsOps }), (e) => e.partialTargetRetained === true)
  for (const h of handles) assert.equal(h.fd, -1)
  assert.deepEqual(await readdir(deliver), ['no-unlink.txt'])
  assert.equal(await readFile(join(deliver, 'no-unlink.txt'), 'utf8'), 'partial-data', 'bytes written before failed fsync remain untouched (not path-unlinked)')
})

function lstatPath(p) {
  return lstat(p)
}

test('rf2 P2 deferred #1: A pending -> choose B -> A reject must NOT show A; B resolve still shows success for B', async (t) => {
  const source = await readFile(new URL('../lib/client.js', import.meta.url), 'utf8')
  const { h, mounted } = await bootOpenPanel(source)
  h.document.querySelectorAll = () => []
  const aDef = deferred()
  const bDef = deferred()
  const written = []
  h.sandbox.navigator.clipboard = {
    writeText(text) {
      written.push(text)
      return written.length === 1 ? aDef.promise : bDef.promise
    }
  }
  const cards = findNodes(mounted.output(), (n) => n.type === 'button' && n.props.className === 'zc-card')
  cards[0].props.onClick()
  await h.flush()
  assert.equal(written.length, 1, 'A clipboard write started')

  cards[1].props.onClick()
  await h.flush()
  assert.equal(written.length, 2, 'B clipboard write started and superseded A')

  aDef.reject(new Error('A late rejection'))
  await h.flush()
  assert.equal(findNodes(mounted.output(), (n) => n.props && n.props['data-testid'] === 'copy-fallback-text').length, 0, 'stale A reject must not render A fallback textarea')
  assert.doesNotMatch(textOf(mounted.output()), /无法自动复制/, 'stale A reject must not emit manual-copy toast for A')
  assert.doesNotMatch(textOf(mounted.output()), /已复制到剪贴板/, 'stale A reject must not emit copied toast')
  assert.equal(h.timeouts.size, 0, 'stale A reject must not schedule a toast timer')

  // Current B is still authoritative and resolves normally.
  bDef.resolve()
  await h.flush()
  assert.match(textOf(mounted.output()), /已复制到剪贴板/)
  mounted.unmount()
  assert.equal(h.timeouts.size, 0)
})

test('rf2 P2 deferred #2: A pending -> close panel (Escape, close button, Corner, Dock, Alt+Z) -> A reject never reopens panel', async (t) => {
  const source = await readFile(new URL('../lib/client.js', import.meta.url), 'utf8')
  const closers = [
    ['Escape', (h, app, mounted) => { h.dispatchKey({ key: 'Escape', target: { tagName: 'BODY' } }); return [] }],
    ['close button', (h, app, mounted) => {
      findNodes(mounted.output(), (n) => n.type === 'button' && n.props.title === '关闭')[0].props.onClick()
      return []
    }],
    ['Alt+Z', (h, app, mounted) => { h.dispatchKey({ key: 'z', altKey: true, target: { tagName: 'BODY' } }); return [] }],
    ['Corner toggle', (h, app) => {
      const corner = h.mount(app.components.get('zichuan-suite:corner'))
      corner.output().props.onClick()
      return [corner]
    }],
    ['Dock 工作台 toggle', (h, app) => {
      const dock = h.mount(app.components.get('zichuan-suite:dock'))
      findNodes(dock.output(), (n) => n.type === 'button' && textOf(n) === '工作台')[0].props.onClick()
      return [dock]
    }]
  ]
  for (const [label, closeFn] of closers) {
    const { h, app, mounted } = await bootOpenPanel(source)
    h.document.querySelectorAll = () => []
    const aDef = deferred()
    let calls = 0
    h.sandbox.navigator.clipboard = { writeText() { calls += 1; return aDef.promise } }
    findNodes(mounted.output(), (n) => n.type === 'button' && n.props.className === 'zc-card')[0].props.onClick()
    await h.flush()
    assert.equal(calls, 1, label + ': A clipboard write pending')

    const extraMounts = closeFn(h, app, mounted)
    await h.flush()
    assert.equal(findNodes(mounted.output(), (n) => n.props && n.props.role === 'dialog').length, 0, label + ': panel closed before A settles')

    aDef.reject(new Error('late A rejection after ' + label))
    await h.flush()
    assert.equal(findNodes(mounted.output(), (n) => n.props && n.props.role === 'dialog').length, 0, label + ': stale A reject must NOT reopen panel')
    assert.doesNotMatch(textOf(mounted.output()), /无法自动复制/, label + ': no stale fallback toast')
    assert.equal(h.timeouts.size, 0, label + ': no stale toast timer scheduled')

    for (const m of extraMounts) m.unmount()
    mounted.unmount()
    assert.equal(h.timeouts.size, 0)
    assert.equal(h.intervals.size, 0)
  }
})

test('rf2 P2 deferred #2b: Dock quick template selection invalidates pending card template A (reject and resolve)', async (t) => {
  const source = await readFile(new URL('../lib/client.js', import.meta.url), 'utf8')
  const { h, app, mounted } = await bootOpenPanel(source)
  h.document.querySelectorAll = () => []
  const aDef = deferred()
  const bDef = deferred()
  let n = 0
  h.sandbox.navigator.clipboard = { writeText() { n += 1; return n === 1 ? aDef.promise : bDef.promise } }
  findNodes(mounted.output(), (node) => node.type === 'button' && node.props.className === 'zc-card')[0].props.onClick()
  await h.flush()
  const dock = h.mount(app.components.get('zichuan-suite:dock'))
  findNodes(dock.output(), (node) => node.type === 'button' && textOf(node) === '写代码')[0].props.onClick()
  await h.flush()
  assert.equal(n, 2)
  aDef.resolve()
  await h.flush()
  assert.doesNotMatch(textOf(mounted.output()), /已复制到剪贴板/, 'A resolve after Dock quick template selection must not toast A success')
  bDef.resolve()
  await h.flush()
  assert.match(textOf(mounted.output()), /已复制到剪贴板/)
  dock.unmount()
  mounted.unmount()
})

test('rf2 P2 deferred #3: A pending -> unmount -> A reject never modifies unmounted instance or shared store', async (t) => {
  const source = await readFile(new URL('../lib/client.js', import.meta.url), 'utf8')
  const { h, app, mounted } = await bootOpenPanel(source)
  h.document.querySelectorAll = () => []
  const aDef = deferred()
  h.sandbox.navigator.clipboard = { writeText: () => aDef.promise }
  findNodes(mounted.output(), (node) => node.type === 'button' && node.props.className === 'zc-card')[0].props.onClick()
  await h.flush()

  // A second live panel shares module store; if stale A called patch(), observer WOULD re-render.
  const observer = h.mount(app.components.get('zichuan-suite:panel'))
  await h.flush()
  const observerRenders = observer.renders()
  const targetRenders = mounted.renders()
  mounted.unmount()

  aDef.reject(new Error('late A rejection after unmount'))
  await h.flush()
  assert.equal(mounted.renders(), targetRenders, 'unmounted instance render count unchanged')
  assert.equal(observer.renders(), observerRenders, 'stale A reject must not even patch shared store after Panel unmount')
  assert.equal(h.timeouts.size, 0, 'all status timers cleaned on unmount and stale A reject creates NO toast timer')
  assert.equal(findNodes(observer.output(), (node) => node.props && node.props['data-testid'] === 'copy-fallback-text').length, 0)

  observer.unmount()
  assert.equal(h.timeouts.size, 0)
  assert.equal(h.intervals.size, 0)
})

test('rf2 P2 deferred #4: A pending -> choose B -> A resolve must NOT show A copy-success toast', async (t) => {
  const source = await readFile(new URL('../lib/client.js', import.meta.url), 'utf8')
  const { h, mounted } = await bootOpenPanel(source)
  h.document.querySelectorAll = () => []
  const aDef = deferred()
  const bDef = deferred()
  let n = 0
  h.sandbox.navigator.clipboard = { writeText() { n += 1; return n === 1 ? aDef.promise : bDef.promise } }
  const cards = findNodes(mounted.output(), (node) => node.type === 'button' && node.props.className === 'zc-card')
  cards[0].props.onClick()
  await h.flush()
  cards[1].props.onClick()
  await h.flush()
  assert.equal(n, 2)

  aDef.resolve()
  await h.flush()
  assert.doesNotMatch(textOf(mounted.output()), /已复制到剪贴板/, 'stale A resolve must not show copied-success toast')
  assert.equal(h.timeouts.size, 0, 'stale A resolve must not start toast timer')

  bDef.resolve()
  await h.flush()
  assert.match(textOf(mounted.output()), /已复制到剪贴板/, 'current B resolve still shows success toast')
  mounted.unmount()
  assert.equal(h.timeouts.size, 0)
})


/* ---------------------------------------------------------------------------
 * ZA-P0-PR4A-REVIEW-FIX-003: deliverFile partial-target diagnostics -> tool output
 * ------------------------------------------------------------------------- */

// Load the real index.js with dependency-free shims for the two frozen @deepseek-ai
// runtime imports, and inject deterministic fsOps into security.js deliverFile so
// `zichuan_deliver.execute` is exercised end-to-end (not just regex/source checks).
async function loadZichuanDeliverTool(t, { deliverDir, fsOps = {} }) {
  const root = await mkdtemp(join(tmpdir(), 'zichuan-rf3-'))
  t.after(() => rm(root, { recursive: true, force: true }))
  const securityUrl = new URL('../lib/security.js', import.meta.url).href
  const indexSrc = await readFile(new URL('../lib/index.js', import.meta.url), 'utf8')
  const shims = {
    'schemastery-shim.mjs':
      'const z = { object: (shape) => ({ shape }), boolean: () => ({ default: (v) => v }), string: () => ({ default: (v) => v }), number: () => ({ default: (v) => v }) }; export default z; export { z }\n',
    'dsh-tools-shim.mjs': 'export function defineTool(spec) { return spec }\n',
    'security-shim.mjs':
      'export * from ' + JSON.stringify(securityUrl) + '\n' +
      'import { deliverFile as realDeliverFile } from ' + JSON.stringify(securityUrl) + '\n' +
      'export async function deliverFile(args) { return realDeliverFile({ ...args, fsOps: globalThis.__ZICHUAN_RF3_FSOPS__ }) }\n'
  }
  for (const [name, content] of Object.entries(shims)) await writeFile(join(root, name), content)
  const modPath = join(root, 'index-under-test.mjs')
  const transformed = indexSrc
    .replace("from './security.js'", 'from ' + JSON.stringify(pathToFileURL(join(root, 'security-shim.mjs')).href))
    .replace("from '@deepseek-ai/schemastery'", 'from ' + JSON.stringify(pathToFileURL(join(root, 'schemastery-shim.mjs')).href))
    .replace("from '@deepseek-ai/dsh-tools'", 'from ' + JSON.stringify(pathToFileURL(join(root, 'dsh-tools-shim.mjs')).href))
  assert.equal(transformed.includes("'@deepseek-ai/"), false, 'frozen runtime imports must be shimmed')
  assert.equal(transformed.includes("'./security.js'"), false, 'security import must be shimmed')
  await writeFile(modPath, transformed)
  const mod = await import(pathToFileURL(modPath).href)
  const tools = new Map()
  mod.apply({ tools: { register: (spec) => tools.set(spec.name, spec) }, inject: () => {} }, { deliverDir })
  const tool = tools.get('zichuan_deliver')
  assert.ok(tool && typeof tool.execute === 'function' && typeof tool.output?.render === 'function')
  globalThis.__ZICHUAN_RF3_FSOPS__ = fsOps
  t.after(() => { delete globalThis.__ZICHUAN_RF3_FSOPS__ })
  return tool
}

function rf3FailFsOps(filename, mode, controller) {
  return {
    link: async () => { const e = new Error('link denied'); e.code = 'EACCES'; throw e },
    open: async (p, flags, m) => {
      const handle = await open(p, flags, m)
      if (String(p).endsWith('/' + filename)) {
        const origStat = handle.stat.bind(handle)
        const origWrite = handle.write.bind(handle)
        const origSync = handle.sync.bind(handle)
        if (mode === 'stat') {
          let calls = 0
          handle.stat = async () => {
            calls += 1
            if (calls === 1) throw Object.assign(new Error('injected stat failure'), { code: 'EBADF' })
            return origStat()
          }
        } else if (mode === 'write') {
          handle.write = async (...args) => {
            const r = await origWrite(...args)
            throw Object.assign(new Error('injected write failure'), { code: 'ENOSPC' })
          }
        } else if (mode === 'fsync') {
          handle.sync = async () => { throw Object.assign(new Error('injected fsync failure'), { code: 'EIO' }) }
        } else if (mode === 'abort') {
          handle.write = async (...args) => {
            const r = await origWrite(...args)
            controller.abort()
            return r
          }
        }
      }
      return handle
    }
  }
}

function assertDeliverRetainedResult(res, args, tool, expectedPath, errorHint) {
  assert.deepEqual(Object.keys(res).sort(), ['bytes', 'message', 'ok', 'path'], 'unchanged output schema')
  assert.equal(res.ok, false)
  assert.equal(res.bytes, 0, 'failed result must not pretend a complete delivery')
  assert.equal(res.path, expectedPath, 'canonical retained target path surfaced, not empty')
  assert.equal(res.path.startsWith('/proc/self/fd/'), false, 'internal fd path never exposed')
  assert.match(res.message, errorHint, 'original error preserved in tool message')
  assert.match(res.message, /部分目标文件已保留/, 'partial target retention disclosed')
  assert.ok(res.message.includes(expectedPath), 'complete canonical target path in message')
  assert.match(res.message, /人工删除后再重试/, 'explicit manual delete then retry guidance')
  const rendered = tool.output.render(args, res).map((x) => x.text).join('\n')
  assert.match(rendered, /^failed:/, 'rendered tool result shows failure')
  assert.ok(rendered.includes(expectedPath), 'rendered tool result shows canonical target path')
  assert.match(rendered, /人工删除后再重试/, 'rendered tool result shows manual cleanup guidance')
  assert.match(rendered, /部分目标文件已保留/, 'rendered tool result shows retention disclosure')
}

test('rf3: stat() failure diagnostic reaches zichuan_deliver output and rendered tool result', async (t) => {
  const { deliver } = await fixture(t)
  const tool = await loadZichuanDeliverTool(t, { deliverDir: deliver, fsOps: rf3FailFsOps('stat-rf3.txt', 'stat') })
  const args = { name: 'stat-rf3.txt', text: 'payload-not-committed' }
  const res = await tool.execute(args, {})
  assertDeliverRetainedResult(res, args, tool, join(deliver, 'stat-rf3.txt'), /EBADF.*injected stat failure/)
  const entries = await readdir(deliver)
  assert.deepEqual(entries, ['stat-rf3.txt'], 'only the retained O_EXCL target remains, zero .tmp files')
})

test('rf3: write and fsync failures surface manual clean-up guidance in final tool result', async (t) => {
  const { deliver } = await fixture(t)
  for (const [mode, hint] of [['write', /ENOSPC.*injected write failure/], ['fsync', /EIO.*injected fsync failure/]]) {
    await t.test('mode=' + mode, async (subT) => {
      const dir = join(deliver, mode)
      await mkdir(dir)
      const tool = await loadZichuanDeliverTool(subT, { deliverDir: dir, fsOps: rf3FailFsOps('fail-' + mode + '.txt', mode) })
      const args = { name: 'fail-' + mode + '.txt', text: 'x'.repeat(16 * 1024) }
      const res = await tool.execute(args, {})
      assertDeliverRetainedResult(res, args, tool, join(dir, 'fail-' + mode + '.txt'), hint)
      assert.deepEqual(await readdir(dir), ['fail-' + mode + '.txt'], 'zero .tmp files left in mode=' + mode)
    })
  }
})

test('rf3: AbortError keeps cancellation semantics and exposes retained partial target path', async (t) => {
  const { deliver } = await fixture(t)
  const controller = new AbortController()
  const tool = await loadZichuanDeliverTool(t, { deliverDir: deliver, fsOps: rf3FailFsOps('abort-rf3.txt', 'abort', controller) })
  const args = { name: 'abort-rf3.txt', text: 'y'.repeat(200 * 1024) }
  const res = await tool.execute(args, { signal: controller.signal })
  assertDeliverRetainedResult(res, args, tool, join(deliver, 'abort-rf3.txt'), /AbortError: delivery aborted/)
  assert.deepEqual(await readdir(deliver), ['abort-rf3.txt'])
})

test('rf3: ordinary failures without retained partial target never misreport retained files', async (t) => {
  const { deliver, root } = await fixture(t)
  const source = join(root, 'src.txt')
  await writeFile(source, 'content')
  await writeFile(join(deliver, 'keep.txt'), 'ORIGINAL')
  const fsOps = { link: async () => { const e = new Error('link denied'); e.code = 'EACCES'; throw e } }
  const tool = await loadZichuanDeliverTool(t, { deliverDir: deliver, fsOps })
  const ordinaryCases = [
    { args: { name: '../escape.txt', text: 'bad' }, hint: /invalid file name/ },
    { args: { name: 'missing-src.txt', path: join(root, 'does-not-exist') }, hint: /ENOENT/ },
    { args: { name: 'dual.txt', text: 'a', path: source }, hint: /mutually exclusive/ },
    { args: { name: 'keep.txt', text: 'overwrite' }, hint: /EEXIST/ }
  ]
  for (const { args, hint } of ordinaryCases) {
    const res = await tool.execute(args, {})
    assert.deepEqual(Object.keys(res).sort(), ['bytes', 'message', 'ok', 'path'])
    assert.equal(res.ok, false)
    assert.equal(res.path, '', 'ordinary failure must not report a retained path for ' + args.name)
    assert.equal(res.bytes, 0)
    assert.match(res.message, hint)
    assert.doesNotMatch(res.message, /部分目标|人工删除后再重试|partial target retained/)
    assert.equal(await readFile(join(deliver, 'keep.txt'), 'utf8'), 'ORIGINAL')
  }
  assert.deepEqual(await readdir(deliver), ['keep.txt'], 'no partial target or .tmp created for ordinary failures')

  // Defensive helper checks: internal /proc/self/fd paths and non-retained errors are never surfaced.
  const fakeInternalPath = formatDeliverFailure({
    message: 'boom', name: 'Error', partialTargetRetained: true, retainedTargetPath: '/proc/self/fd/9/leak.txt'
  })
  assert.deepEqual(fakeInternalPath, { ok: false, path: '', bytes: 0, message: 'boom' })
  assert.equal(fakeInternalPath.message.includes('/proc/self/fd/'), false)
  const plainError = formatDeliverFailure(Object.assign(new Error('safeName rejected'), { code: 'ERR_INVALID_ARG' }))
  assert.deepEqual(plainError, { ok: false, path: '', bytes: 0, message: 'ERR_INVALID_ARG: safeName rejected' }, 'original error code preserved for ordinary failures too')
})
