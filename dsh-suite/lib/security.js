import { spawn as nodeSpawn } from 'node:child_process'
import process from 'node:process'
import os from 'node:os'
import { constants as fsConstants, createWriteStream } from 'node:fs'
import { mkdir, open, realpath, lstat, link, unlink, statfs } from 'node:fs/promises'
import { isAbsolute, join, relative, resolve, sep } from 'node:path'
import { randomUUID } from 'node:crypto'
import { pipeline } from 'node:stream/promises'

const MAX_BODY_BYTES = 8192
const MAX_OUTPUT_BYTES = 64 * 1024
const MIN_TIMEOUT_MS = 1000
const MAX_TIMEOUT_MS = 600000

// The HTTP panel exposes only the three actions already rendered by client.js.
export const HTTP_OPERATIONS = Object.freeze({
  build: Object.freeze({ executable: 'pnpm', argv: Object.freeze(['run', 'build']) }),
  test: Object.freeze({ executable: 'pnpm', argv: Object.freeze(['test']) }),
  'node-version': Object.freeze({ executable: process.execPath, argv: Object.freeze(['--version']) })
})

export function createBusyGate() {
  let active = null
  return {
    acquire() {
      if (active !== null) return null
      const token = Symbol('busy-lease')
      active = token
      let released = false
      return () => {
        if (released) return
        released = true
        if (active === token) active = null
      }
    },
    get busy() {
      return active !== null
    }
  }
}

function sendJson(res, status, body) {
  if (res.destroyed || res.writableEnded) return
  const payload = JSON.stringify(body)
  res.writeHead(status, {
    'content-type': 'application/json; charset=utf-8',
    'cache-control': 'no-store',
    'content-length': Buffer.byteLength(payload)
  })
  res.end(payload)
}

export function createHttpBuildHandler({ projectRoot, maxTimeoutMs = MAX_TIMEOUT_MS, runProcess = runHttpProcess } = {}) {
  const busyGate = createBusyGate()
  return async (req, res) => {
    if (req.method !== 'POST') {
      sendJson(res, 405, { ok: false, error: 'method_not_allowed', message: 'POST only' })
      req.resume?.()
      return
    }
    const contentType = String(req.headers?.['content-type'] ?? '').split(';', 1)[0].trim().toLowerCase()
    if (contentType !== 'application/json') {
      sendJson(res, 400, { ok: false, error: 'invalid_request', message: 'content-type must be application/json' })
      req.resume?.()
      return
    }
    let controller
    let releaseBusy
    let responseClosed = false
    const onResponseClose = () => {
      if (!res.writableEnded) {
        responseClosed = true
        controller?.abort()
      }
    }
    res.once('close', onResponseClose)
    try {
      const body = await readJsonBody(req)
      const operation = await validateHttpBuildRequest(body, projectRoot, maxTimeoutMs)
      releaseBusy = busyGate.acquire()
      if (!releaseBusy) {
        sendJson(res, 429, { ok: false, error: 'build_busy', message: '另一个构建还在运行' })
        return
      }
      controller = new AbortController()
      if (responseClosed) controller.abort()
      const result = await runProcess({ ...operation, signal: controller.signal })
      if (!responseClosed && !res.destroyed) {
        sendJson(res, 200, {
          ok: result.code === 0 && !result.timedOut && !result.aborted,
          exitCode: result.code,
          timedOut: result.timedOut,
          aborted: result.aborted,
          operation: operation.operation,
          cwd: operation.cwd,
          durationMs: result.durationMs,
          output: result.output || '(no output)'
        })
      }
    } catch (error) {
      if (!responseClosed && !res.destroyed) {
        const status = Number.isInteger(error?.status) ? error.status : 500
        sendJson(res, status, {
          ok: false,
          error: status === 413 ? 'payload_too_large' : status < 500 ? 'invalid_request' : 'internal_error',
          message: status < 500 ? error.message : 'HTTP build failed'
        })
      }
    } finally {
      res.removeListener('close', onResponseClose)
      if (releaseBusy) releaseBusy()
    }
  }
}

export class HttpInputError extends Error {
  constructor(status, message) {
    super(message)
    this.name = 'HttpInputError'
    this.status = status
  }
}

async function diskFreeGb(path, statfsImpl) {
  try {
    const info = await statfsImpl(path)
    return Math.round((info.bavail * info.bsize) / 1e9 * 10) / 10
  } catch {
    return -1
  }
}

export function createStatusHandler({ allowHttpBuild, version, startedAt, sdcardPath = '/sdcard', rootPath = '/', statfsImpl = statfs }) {
  return async (req, res) => {
    if (req.method !== 'GET') {
      sendJson(res, 405, { ok: false, error: 'method_not_allowed', message: 'GET only' })
      req.resume?.()
      return
    }
    const [phoneGb, rootGb] = await Promise.all([diskFreeGb(sdcardPath, statfsImpl), diskFreeGb(rootPath, statfsImpl)])
    sendJson(res, 200, {
      name: '子川助手',
      version,
      node: process.version,
      platform: `${os.type()} ${os.release()} · ${process.arch}`,
      uptimeSec: Math.max(0, Math.round((Date.now() - startedAt) / 1000)),
      processUptimeSec: Math.round(process.uptime()),
      diskFreeGb: { sdcard: phoneGb, root: rootGb },
      memFreeGb: Math.round((os.freemem() / 1e9) * 10) / 10,
      cpuLoad: Math.round(os.loadavg()[0] * 100) / 100,
      tools: ['zichuan_build', 'zichuan_deliver'],
      httpBuild: allowHttpBuild === true
    })
  }
}

export function createPingHandler({ version }) {
  return (req, res) => {
    if (req.method !== 'GET') {
      sendJson(res, 405, { ok: false, error: 'method_not_allowed', message: 'GET only' })
      req.resume?.()
      return
    }
    sendJson(res, 200, { ok: true, version })
  }
}

export function safeName(input, fallback = 'zichuan-output.txt') {
  const value = input === undefined || input === null || input === '' ? fallback : input
  if (typeof value !== 'string') throw new TypeError('name must be a string')
  const normalized = value.normalize('NFC')
  if (
    normalized.length === 0 ||
    normalized.length > 120 ||
    normalized === '.' ||
    normalized === '..' ||
    normalized.startsWith('.') ||
    normalized.endsWith('.') ||
    normalized.endsWith(' ') ||
    !/^[\p{L}\p{N}][\p{L}\p{N}._ -]{0,119}$/u.test(normalized) ||
    /[\\/\u0000-\u001f\u007f]/u.test(normalized)
  ) throw new TypeError('invalid file name')
  return normalized
}

function subdirSegments(value) {
  if (value === undefined || value === null || value === '') return []
  if (typeof value !== 'string' || value.includes('\\') || isAbsolute(value)) {
    throw new TypeError('subdir must be a relative path')
  }
  const parts = value.split('/')
  if (parts.some((part) => !part || part === '.' || part === '..')) {
    throw new TypeError('invalid subdir path')
  }
  return parts.map((part) => safeName(part))
}

function isWithin(root, candidate) {
  const rel = relative(root, candidate)
  return rel === '' || (rel !== '..' && !rel.startsWith('..' + sep) && !isAbsolute(rel))
}

export async function validateHttpBuildRequest(body, projectRoot, maxTimeoutMs = MAX_TIMEOUT_MS) {
  if (!body || typeof body !== 'object' || Array.isArray(body)) {
    throw new HttpInputError(400, 'request body must be an object')
  }
  if (Object.keys(body).some((key) => !['operation', 'cwd', 'timeoutMs'].includes(key))) {
    throw new HttpInputError(400, 'unexpected request field')
  }
  if (typeof body.operation !== 'string' || !Object.hasOwn(HTTP_OPERATIONS, body.operation)) {
    throw new HttpInputError(400, 'unknown operation')
  }
  let timeoutMs = Math.min(300000, MAX_TIMEOUT_MS, maxTimeoutMs)
  if (body.timeoutMs !== undefined) {
    if (!Number.isSafeInteger(body.timeoutMs) || body.timeoutMs < MIN_TIMEOUT_MS || body.timeoutMs > Math.min(MAX_TIMEOUT_MS, maxTimeoutMs)) {
      throw new HttpInputError(400, 'timeoutMs must be an integer between 1000 and 600000')
    }
    timeoutMs = body.timeoutMs
  }
  let cwd
  try {
    const root = await realpath(projectRoot)
    if (body.cwd !== undefined && typeof body.cwd !== 'string') throw new Error('cwd must be a string')
    const requested = body.cwd ? resolve(root, body.cwd) : root
    cwd = await realpath(requested)
    const info = await lstat(cwd)
    if (!info.isDirectory() || !isWithin(root, cwd)) throw new Error('cwd outside project root')
  } catch (error) {
    throw new HttpInputError(400, 'cwd must resolve to a directory inside the project root')
  }
  return { ...HTTP_OPERATIONS[body.operation], operation: body.operation, cwd, timeoutMs }
}

export function readJsonBody(req, limit = MAX_BODY_BYTES) {
  return new Promise((resolveBody, reject) => {
    let bytes = 0
    const chunks = []
    let settled = false
    const cleanup = () => {
      req.removeListener('data', onData)
      req.removeListener('end', onEnd)
      req.removeListener('error', onError)
      req.removeListener('aborted', onAborted)
    }
    const fail = (error) => {
      if (settled) return
      settled = true
      cleanup()
      reject(error)
    }
    const onData = (chunk) => {
      const buffer = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk)
      bytes += buffer.length
      if (bytes > limit) {
        fail(new HttpInputError(413, 'request body too large'))
        req.resume?.()
        return
      }
      chunks.push(buffer)
    }
    const onEnd = () => {
      if (settled) return
      settled = true
      cleanup()
      try {
        const text = Buffer.concat(chunks, bytes).toString('utf8')
        resolveBody(JSON.parse(text || '{}'))
      } catch {
        reject(new HttpInputError(400, 'invalid JSON'))
      }
    }
    const onError = () => fail(new HttpInputError(400, 'request body read failed'))
    const onAborted = () => fail(new HttpInputError(400, 'request aborted'))
    req.on('data', onData)
    req.on('end', onEnd)
    req.on('error', onError)
    req.on('aborted', onAborted)
  })
}

function safeEnvironment(source) {
  const allowed = ['PATH', 'HOME', 'TMPDIR', 'TMP', 'TEMP', 'LANG', 'LC_ALL', 'ANDROID_HOME', 'ANDROID_SDK_ROOT', 'JAVA_HOME', 'PUB_CACHE', 'PNPM_HOME', 'CI']
  const env = {}
  for (const key of allowed) if (typeof source[key] === 'string') env[key] = source[key]
  return env
}

export function runHttpProcess({ executable, argv, cwd, timeoutMs, signal, spawnImpl = nodeSpawn, env = process.env }) {
  return new Promise((resolveRun) => {
    const started = Date.now()
    let child
    let timer
    let settled = false
    let timedOut = false
    let aborted = false
    let output = Buffer.alloc(0)
    const cleanup = () => {
      if (timer) clearTimeout(timer)
      if (signal) signal.removeEventListener('abort', onAbort)
    }
    const finish = (code, error) => {
      if (settled) return
      settled = true
      cleanup()
      if (error) output = Buffer.concat([output, Buffer.from('\n' + error.message)]).subarray(-MAX_OUTPUT_BYTES)
      resolveRun({
        code: typeof code === 'number' ? code : -1,
        timedOut,
        aborted,
        output: output.toString('utf8'),
        durationMs: Date.now() - started
      })
    }
    const killTree = () => {
      if (!child || !child.pid) return
      try {
        if (process.platform !== 'win32') process.kill(-child.pid, 'SIGKILL')
        else child.kill('SIGKILL')
      } catch {
        try { child.kill('SIGKILL') } catch {}
      }
    }
    const onAbort = () => {
      aborted = true
      killTree()
    }
    if (signal?.aborted) {
      aborted = true
      finish(-1)
      return
    }
    try {
      child = spawnImpl(executable, [...argv], {
        cwd,
        env: safeEnvironment(env),
        detached: process.platform !== 'win32',
        shell: false,
        windowsHide: true,
        stdio: ['ignore', 'pipe', 'pipe']
      })
    } catch (error) {
      finish(-1, error)
      return
    }
    const append = (chunk) => {
      const next = Buffer.isBuffer(chunk) ? chunk : Buffer.from(chunk)
      output = Buffer.concat([output, next]).subarray(-MAX_OUTPUT_BYTES)
    }
    child.stdout?.on('data', append)
    child.stderr?.on('data', append)
    child.once('error', (error) => finish(-1, error))
    child.once('close', (code) => finish(code ?? -1))
    if (signal) signal.addEventListener('abort', onAbort, { once: true })
    timer = setTimeout(() => {
      timedOut = true
      killTree()
    }, timeoutMs)
    if (signal?.aborted) onAbort()
  })
}

async function openDirectory(path) {
  return open(path, fsConstants.O_RDONLY | (fsConstants.O_DIRECTORY || 0) | (fsConstants.O_NOFOLLOW || 0))
}

export async function deliverFile({ deliverDir, name, subdir, text, sourcePath, signal }) {
  const filename = safeName(name)
  const segments = subdirSegments(subdir)
  if ((typeof text === 'string') === Boolean(sourcePath)) {
    throw new TypeError('provide exactly one of text or sourcePath')
  }
  await mkdir(deliverDir, { recursive: true })
  const root = await realpath(deliverDir)
  let dirHandle = await openDirectory(root)
  let tempHandle
  let sourceHandle
  let tempPath
  let targetPath
  try {
    for (const segment of segments) {
      const anchoredParent = '/proc/self/fd/' + dirHandle.fd
      const childPath = join(anchoredParent, segment)
      try { await mkdir(childPath) } catch (error) { if (error.code !== 'EEXIST') throw error }
      const nextHandle = await openDirectory(childPath)
      await dirHandle.close()
      dirHandle = nextHandle
    }
    const anchoredDir = '/proc/self/fd/' + dirHandle.fd
    targetPath = join(root, ...segments, filename)
    const tempName = '.zc-' + randomUUID() + '.tmp'
    tempPath = join(anchoredDir, tempName)
    const finalPath = join(anchoredDir, filename)
    if (typeof text === 'string') {
      tempHandle = await open(tempPath, fsConstants.O_RDWR | fsConstants.O_CREAT | fsConstants.O_EXCL | (fsConstants.O_NOFOLLOW || 0), 0o600)
      await tempHandle.writeFile(text, 'utf8')
    } else {
      if (typeof sourcePath !== 'string' || sourcePath.length === 0 || sourcePath.includes('\0')) throw new Error('sourcePath must be a valid path')
      const requestedSource = resolve(sourcePath)
      const requestedInfo = await lstat(requestedSource)
      if (requestedInfo.isSymbolicLink() || !requestedInfo.isFile()) throw new Error('source must be a regular non-symlink file')
      const source = await realpath(requestedSource)
      sourceHandle = await open(source, fsConstants.O_RDONLY | (fsConstants.O_NOFOLLOW || 0))
      const openedInfo = await sourceHandle.stat()
      // Compare against the inode seen at the requested path, not the realpath() target:
      // a symlink swapped in between lstat() and realpath() resolves to a different inode and is rejected here.
      if (!openedInfo.isFile() || openedInfo.dev !== requestedInfo.dev || openedInfo.ino !== requestedInfo.ino) throw new Error('source changed while opening')
      await pipeline(sourceHandle.createReadStream(), createWriteStream(tempPath, { flags: 'wx', mode: 0o600 }), { signal })
      sourceHandle = null
      tempHandle = await open(tempPath, fsConstants.O_RDWR | (fsConstants.O_NOFOLLOW || 0))
    }
    if (signal?.aborted) throw Object.assign(new Error('delivery aborted'), { name: 'AbortError' })
    await tempHandle.sync()
    const deliveredInfo = await tempHandle.stat()
    await tempHandle.close()
    tempHandle = null
    // link() is an atomic no-replace commit: a concurrent writer cannot overwrite an existing target.
    await link(tempPath, finalPath)
    await unlink(tempPath)
    return { ok: true, path: targetPath, bytes: deliveredInfo.size, message: '' }
  } finally {
    if (tempHandle) await tempHandle.close().catch(() => {})
    if (sourceHandle) await sourceHandle.close().catch(() => {})
    if (tempPath) await unlink(tempPath).catch(() => {})
    await dirHandle.close().catch(() => {})
  }
}
