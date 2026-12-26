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
const DEFAULT_CONFIG_TIMEOUT_MS = 900000
const MAX_CONFIG_TIMEOUT_MS = 900000
// Independent HTTP runtime hard cap: never relaxed by model config maxTimeoutMs=900000.
const HTTP_MAX_TIMEOUT_MS = 600000
const MAX_TIMEOUT_MS = HTTP_MAX_TIMEOUT_MS

// Hard-link errnos documented by runtime/patches/fs-create-link-denial.diff
// (SELinux EACCES denial plus unsupported/exdev/link-count limits). EEXIST is
// deliberately NOT in this set: an existing target must never be replaced.
const LINK_UNAVAILABLE_ERRNOS = new Set(['EACCES', 'EPERM', 'EXDEV', 'ENOTSUP', 'EMLINK'])

/**
 * Config-layer normalization for shared `settings.maxTimeoutMs` in [1000, 900000].
 * - default / undefined / non-integer / NaN / Infinity / negative / 0 / <1000 -> 900000
 * - values > 900000 -> 900000
 * Model-side `zichuan_build` keeps its original 900000 ms configuration ceiling;
 * HTTP /zichuan/api/build separately applies HTTP_MAX_TIMEOUT_MS (600000).
 */
export function normalizeMaxTimeoutMs(value) {
  if (typeof value !== 'number' || !Number.isInteger(value)) return DEFAULT_CONFIG_TIMEOUT_MS
  if (value < MIN_TIMEOUT_MS || value > MAX_CONFIG_TIMEOUT_MS) return DEFAULT_CONFIG_TIMEOUT_MS
  return value
}

/** Model-side per-call timeout resolution (preserves `args.timeoutMs ?? 600000` default). */
export function resolveModelTimeoutMs(requestedTimeoutMs, maxTimeoutMs) {
  return Math.min(Math.max(requestedTimeoutMs ?? 600000, MIN_TIMEOUT_MS), normalizeMaxTimeoutMs(maxTimeoutMs))
}

function httpTimeoutCeiling(maxTimeoutMs) {
  if (!Number.isSafeInteger(maxTimeoutMs) || maxTimeoutMs < MIN_TIMEOUT_MS) return HTTP_MAX_TIMEOUT_MS
  return Math.min(maxTimeoutMs, HTTP_MAX_TIMEOUT_MS)
}

/**
 * Formats a deliverFile failure into the unchanged `zichuan_deliver` output schema
 * (ok/path/bytes/message). When deliverFile reports a retained partial O_EXCL target,
 * surface its canonical path and explicit manual-delete-then-retry guidance to the model
 * instead of hiding it behind an empty path. Internal /proc/self/fd paths are never exposed.
 */
export function formatDeliverFailure(error) {
  const rawMessage = String(error?.message ?? error)
  const name = typeof error?.name === 'string' && error.name !== 'Error' ? error.name : ''
  const code = typeof error?.code === 'string' && error.code.length > 0 ? error.code : ''
  const prefix = [name, code].filter(Boolean).join(' ')
  const originalMessage = prefix && !rawMessage.includes(prefix) ? prefix + ': ' + rawMessage : rawMessage
  const retainedPath = typeof error?.retainedTargetPath === 'string' ? error.retainedTargetPath : ''
  const isCanonicalPath = retainedPath.startsWith('/') &&
    !retainedPath.startsWith('/proc/self/fd/') &&
    !retainedPath.includes('\0')
  if (error?.partialTargetRetained === true && isCanonicalPath) {
    return {
      ok: false,
      path: retainedPath,
      bytes: 0,
      message: originalMessage +
        '；部分目标文件已保留在 ' + retainedPath +
        '（未覆盖已有文件，请勿直接使用该不完整文件；请人工删除后再重试）'
    }
  }
  return { ok: false, path: '', bytes: 0, message: originalMessage }
}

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
  const httpMaxTimeoutMs = httpTimeoutCeiling(maxTimeoutMs)
  let timeoutMs = Math.min(300000, httpMaxTimeoutMs)
  if (body.timeoutMs !== undefined) {
    if (!Number.isSafeInteger(body.timeoutMs) || body.timeoutMs < MIN_TIMEOUT_MS || body.timeoutMs > httpMaxTimeoutMs) {
      throw new HttpInputError(400, 'timeoutMs must be an integer between 1000 and ' + httpMaxTimeoutMs)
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

async function openDirectory(path, openImpl = open) {
  return openImpl(path, fsConstants.O_RDONLY | (fsConstants.O_DIRECTORY || 0) | (fsConstants.O_NOFOLLOW || 0))
}

// In-process per-target serialization (cross-process exclusion still comes from
// kernel O_EXCL / link() no-replace semantics, never from this lock alone).
const _deliverLocks = new Map()

function withDeliverLock(key, fn) {
  const prev = _deliverLocks.get(key) || Promise.resolve()
  const run = prev.then(fn)
  const settled = run.catch(() => {})
  _deliverLocks.set(key, settled)
  return run.finally(() => {
    if (_deliverLocks.get(key) === settled) _deliverLocks.delete(key)
  })
}

export async function deliverFile({ deliverDir, name, subdir, text, sourcePath, signal, fsOps = {} }) {
  const filename = safeName(name)
  const segments = subdirSegments(subdir)
  if ((typeof text === 'string') === Boolean(sourcePath)) {
    throw new TypeError('provide exactly one of text or sourcePath')
  }
  await mkdir(deliverDir, { recursive: true })
  const root = await realpath(deliverDir)
  const targetPath = join(root, ...segments, filename)
  return withDeliverLock(targetPath, () =>
    commitDeliver({ root, segments, filename, targetPath, text, sourcePath, signal, fsOps })
  )
}

async function commitDeliver({ root, segments, filename, targetPath, text, sourcePath, signal, fsOps }) {
  const linkImpl = fsOps.link || link
  const openImpl = fsOps.open || open
  const lstatImpl = fsOps.lstat || lstat
  const unlinkImpl = fsOps.unlink || unlink
  const nofollow = fsConstants.O_NOFOLLOW || 0

  let dirHandle = await openDirectory(root, openImpl)
  let tempHandle
  let sourceHandle
  let tempPath
  try {
    for (const segment of segments) {
      const anchoredParent = '/proc/self/fd/' + dirHandle.fd
      const childPath = join(anchoredParent, segment)
      try { await mkdir(childPath) } catch (error) { if (error.code !== 'EEXIST') throw error }
      const nextHandle = await openDirectory(childPath, openImpl)
      await dirHandle.close()
      dirHandle = nextHandle
    }
    const anchoredDir = '/proc/self/fd/' + dirHandle.fd
    const tempName = '.zc-' + randomUUID() + '.tmp'
    tempPath = join(anchoredDir, tempName)
    // All writes/links/unlinks below go through the held directory FD anchor.
    const finalPath = join(anchoredDir, filename)
    if (typeof text === 'string') {
      tempHandle = await openImpl(tempPath, fsConstants.O_RDWR | fsConstants.O_CREAT | fsConstants.O_EXCL | nofollow, 0o600)
      await tempHandle.writeFile(text, 'utf8')
    } else {
      if (typeof sourcePath !== 'string' || sourcePath.length === 0 || sourcePath.includes('\0')) throw new Error('sourcePath must be a valid path')
      const requestedSource = resolve(sourcePath)
      const requestedInfo = await lstatImpl(requestedSource)
      if (requestedInfo.isSymbolicLink() || !requestedInfo.isFile()) throw new Error('source must be a regular non-symlink file')
      const source = await realpath(requestedSource)
      sourceHandle = await openImpl(source, fsConstants.O_RDONLY | nofollow)
      const openedInfo = await sourceHandle.stat()
      // Compare against the inode seen at the requested path, not the realpath() target:
      // a symlink swapped in between lstat() and realpath() resolves to a different inode and is rejected here.
      if (!openedInfo.isFile() || openedInfo.dev !== requestedInfo.dev || openedInfo.ino !== requestedInfo.ino) throw new Error('source changed while opening')
      await pipeline(sourceHandle.createReadStream(), createWriteStream(tempPath, { flags: 'wx', mode: 0o600 }), { signal })
      sourceHandle = null
      tempHandle = await openImpl(tempPath, fsConstants.O_RDWR | nofollow)
    }
    if (signal?.aborted) throw Object.assign(new Error('delivery aborted'), { name: 'AbortError' })
    await tempHandle.sync()
    const deliveredInfo = await tempHandle.stat()

    // Primary path: link() is an atomic no-replace commit.
    let linkError = null
    try {
      await linkImpl(tempPath, finalPath)
    } catch (error) {
      linkError = error
    }
    if (!linkError) {
      await unlinkImpl(tempPath)
      return { ok: true, path: targetPath, bytes: deliveredInfo.size, message: '' }
    }
    if (!LINK_UNAVAILABLE_ERRNOS.has(linkError.code)) throw linkError

    // Fallback when hard link is denied/unsupported (e.g. Android SELinux EACCES):
    // kernel O_EXCL creation guarantees NO existing target can ever be overwritten
    // (no rename-overwrite, no non-exclusive copyFile). Visibility is NON-ATOMIC:
    // bytes stream into the new file in place, which is stated explicitly in message.
    //
    // Failure cleanup trade-off (same policy as runtime/patches/fs-create-exclusive.diff):
    // Node fs exposes NO atomic "unlink only if inode still matches" primitive on the
    // target filesystems, and lstat()+unlink() is TOCTOU-unsafe (another writer can swap
    // the pathname between check and unlink). Therefore failure cleanup NEVER unlinks
    // finalPath by pathname: it closes every handle and removes only our private staged
    // `.zc-<uuid>.tmp` file, retaining any partial target we created with explicit
    // diagnostics (`partialTargetRetained`, `retainedTargetPath`, `cleanupMessage`).
    // A subsequent delivery to the same name still fails closed with EEXIST.
    let targetHandle = null
    let targetClosed = false
    let createdByUs = false
    let committed = false
    let finalStat = null
    let ownedStat = null
    let failure = null
    try {
      targetHandle = await openImpl(finalPath, fsConstants.O_WRONLY | fsConstants.O_CREAT | fsConstants.O_EXCL | nofollow, 0o600)
      createdByUs = true
      ownedStat = await targetHandle.stat()
      const buffer = Buffer.alloc(64 * 1024)
      let offset = 0
      while (offset < deliveredInfo.size) {
        if (signal?.aborted) throw Object.assign(new Error('delivery aborted'), { name: 'AbortError' })
        const remaining = deliveredInfo.size - offset // safe positive: offset < size
        const slice = remaining < buffer.length ? remaining : buffer.length
        const { bytesRead } = await tempHandle.read(buffer, 0, slice, offset)
        if (bytesRead === 0) throw new Error('staged file unexpectedly truncated during fallback')
        let written = 0
        while (written < bytesRead) {
          const { bytesWritten } = await targetHandle.write(buffer, written, bytesRead - written, offset + written)
          written += bytesWritten
        }
        offset += bytesRead
      }
      if (signal?.aborted) throw Object.assign(new Error('delivery aborted'), { name: 'AbortError' })
      await targetHandle.sync()
      finalStat = await targetHandle.stat()
      if (finalStat.size !== deliveredInfo.size || finalStat.dev !== ownedStat.dev || finalStat.ino !== ownedStat.ino) {
        throw new Error('exclusive fallback size or inode mismatch')
      }
      await targetHandle.close()
      targetClosed = true
      targetHandle = null
      committed = true
    } catch (error) {
      failure = error
    } finally {
      if (targetHandle && !targetClosed) {
        try { await targetHandle.close(); targetClosed = true } catch {}
      }
      targetHandle = null
    }
    if (!committed) {
      if (createdByUs) {
        // Deterministic test seam: invoked after our O_EXCL inode was observed and
        // after target handle close, before outer staged-temp cleanup finishes.
        if (typeof fsOps.beforeFailureCleanup === 'function') {
          try { await fsOps.beforeFailureCleanup({ finalPath, targetPath, ownedStat, error: failure }) } catch {}
        }
        if (!failure) failure = new Error('exclusive fallback did not complete')
        const note = 'exclusive fallback incomplete; partial target retained at ' + targetPath +
          ' (never unlinked by path to protect external replacements; non-atomic visibility; remove manually before retry)'
        try {
          failure.partialTargetRetained = true
          failure.retainedTargetPath = targetPath
          failure.cleanupMessage = note
        } catch {}
        if (failure.partialTargetRetained !== true) {
          const wrapped = new Error(note + ': ' + String(failure?.message || failure), { cause: failure })
          if (failure?.code) wrapped.code = failure.code
          if (failure?.name && failure.name !== 'Error') wrapped.name = failure.name
          throw wrapped
        }
      }
      throw failure || new Error('exclusive fallback failed')
    }
    await unlinkImpl(tempPath)
    return {
      ok: true,
      path: targetPath,
      bytes: finalStat.size,
      message: 'hard link ' + linkError.code + ' unavailable; delivered via O_EXCL no-overwrite exclusive copy (non-atomic visibility)'
    }
  } finally {
    if (tempHandle) await tempHandle.close().catch(() => {})
    if (sourceHandle) await sourceHandle.close().catch(() => {})
    if (tempPath) await unlinkImpl(tempPath).catch(() => {})
    await dirHandle.close().catch(() => {})
  }
}
