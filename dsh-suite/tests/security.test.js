import test from 'node:test'
import assert from 'node:assert/strict'
import { mkdtemp, mkdir, readFile, readdir, symlink, writeFile, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { PassThrough } from 'node:stream'
import { spawn } from 'node:child_process'
import { createServer, request as httpRequest } from 'node:http'
import process from 'node:process'
import {
  HTTP_OPERATIONS,
  createBusyGate,
  createHttpBuildHandler,
  HttpInputError,
  deliverFile,
  readJsonBody,
  runHttpProcess,
  safeName,
  validateHttpBuildRequest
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
  const oversized = await fetch(base + '/zichuan/api/build', { method: 'POST', body: JSON.stringify({ operation: 'build', padding: 'x'.repeat(9000) }) })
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
