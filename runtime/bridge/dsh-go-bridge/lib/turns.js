// Turn pause/resume (V5.0.5 · P0 · 4; docs/v5.0.5-turn-pause-contract.md).
//
// The engine has no pause primitive, so pausing is honest interruption with a
// distinguished cause: the live attempt aborts with the `paused-by-user` hook
// cause, which commits the safe visible prefix as an interrupted assistant
// message and keeps the pending inbox (`agent.cancel(..., {keepInbox:true})`).
// The pause point lives in this bridge process; resuming wakes the same agent
// with a synthetic `turn-resume` note (a source kind no chat UI draws) that
// names the paused turn, so the model continues from the breakpoint instead of
// rewriting. Nothing here fabricates text: content after resume is a fresh
// model response that continues the interrupted one.
//
// Routes (all behind the same route guard as the rest of /dsh-go):
//   GET  /dsh-go/v1/turns           capability read: {supported, version, pause, resume}
//   POST /dsh-go/v1/turns/pause     {sessionId} -> {paused, sessionId, turn}
//   POST /dsh-go/v1/turns/resume    {sessionId} -> {resumed, sessionId, fromTurn, turn}
//
// Errors use {error:{code,message}} with the codes the app's turn-control
// client maps to UI states: session-not-found, turn-not-running,
// turn-not-paused, turn-pause-expired, unavailable.

import { randomUUID } from "node:crypto";

const ROOT = "/dsh-go/v1/turns";
const PAUSE_CAUSE = "paused-by-user";
const RESUME_SOURCE = "turn-resume";
/** One pause point survives this long; the bridge process restarting drops it sooner. */
const HOLD_MS = 2 * 60 * 60 * 1000;
const RESUME_TEXT =
  "上一条回复被用户暂停，现在继续：从上一条被打断的回复接着写，不要重复已经输出过的内容，" +
  "也不要重新开头。如果它当时停在工具调用上，就把那个调用之后的步骤补完。";
const MAX_SESSION = 256;
const CONTROL = /\u0000-\u001f\u007f/;
const errorBody = (code, message) => ({ error: { code, message } });

export function turnControlUnavailable(req) {
  try {
    const path = new URL(req.url ?? "/", "http://dsh-go.invalid").pathname;
    if (path === `${ROOT}/pause` || path === `${ROOT}/resume`)
      return errorBody("unavailable", "Turn control is not installed on this host.");
  } catch {}
}

/** Parses and validates the one-string body; null means "bad request". */
function readSessionId(raw) {
  try {
    const body = JSON.parse(raw.toString("utf8"));
    if (body === null || typeof body !== "object" || Array.isArray(body)) return null;
    const keys = Object.keys(body);
    if (keys.length !== 1 || keys[0] !== "sessionId") return null;
    const id = body.sessionId;
    return typeof id === "string" && id.length > 0 && id.length <= MAX_SESSION && !CONTROL.test(id) ? id : null;
  } catch {
    return null;
  }
}

export function createTurnControl(ctx, { readBody, send }) {
  /** sessionId -> { turn, at }; pause points held by this bridge generation. */
  const paused = new Map();

  /** undefined means the engine seam is missing (503); a Map-like answer is required. */
  const agentsSeam = () => {
    try {
      const agents = ctx.get("agents");
      return agents !== null && typeof agents?.get === "function" ? agents : undefined;
    } catch {
      return undefined;
    }
  };

  const dropExpired = (sessionId) => {
    const record = paused.get(sessionId);
    if (record === undefined) return undefined;
    if (Date.now() - record.at > HOLD_MS) {
      paused.delete(sessionId);
      return undefined;
    }
    return record;
  };

  /** A frozen synthetic note; `structuredClone` + deepFreeze matches freezeMessage. */
  const resumeNote = (pausedTurn) => {
    const message = {
      id: randomUUID(),
      role: "user",
      content: [{ type: "text", text: RESUME_TEXT }],
      source: { kind: RESUME_SOURCE, pausedTurn },
    };
    return structuredClone(message);
  };

  return {
    async handle(req, res, path) {
      if (path !== ROOT && path !== `${ROOT}/pause` && path !== `${ROOT}/resume`) return false;

      if (path === ROOT) {
        if (req.method !== "GET" && req.method !== "HEAD") {
          req.resume();
          send(res, 405, errorBody("method-not-allowed", "Use GET."));
          return true;
        }
        req.resume();
        // Advertised whenever the bridge runs: the routes themselves answer
        // 503 when the engine seam is missing, so a stale read never lies.
        send(res, 200, { supported: true, version: 1, pause: true, resume: true });
        return true;
      }

      if (req.method !== "POST") {
        req.resume();
        send(res, 405, errorBody("method-not-allowed", "Use POST."));
        return true;
      }
      let sessionId;
      try {
        sessionId = readSessionId(await readBody(req, MAX_SESSION * 8));
      } catch {
        sessionId = null;
      }
      if (sessionId === null) {
        req.resume();
        send(res, 400, errorBody("bad-request", "Body must be {\"sessionId\": string}."));
        return true;
      }

      if (path === `${ROOT}/pause`) {
        const agents = agentsSeam();
        if (agents === undefined) {
          req.resume();
          send(res, 503, errorBody("unavailable", "Turn control is not installed on this host."));
          return true;
        }
        const agent = agents.get(sessionId);
        if (agent === undefined) {
          req.resume();
          send(res, 404, errorBody("session-not-found", `session "${sessionId}" is not attached`));
          return true;
        }
        const status = typeof agent.status === "string" ? agent.status : agent.phase?.kind;
        if (status !== "running") {
          req.resume();
          send(res, 409, errorBody("turn-not-running", "no active turn to pause"));
          return true;
        }
        const turn = agent.phase?.turn ?? agent.phase?.lastTurn;
        if (!Number.isInteger(turn) || turn <= 0) {
          req.resume();
          send(res, 409, errorBody("turn-not-running", "the running turn has no number"));
          return true;
        }
        paused.set(sessionId, { turn, at: Date.now() });
        // The engine commits the visible prefix as an interrupted assistant
        // message and answers turn/end aborted/hook(paused-by-user); the
        // pending inbox survives, so nothing queued behind is lost.
        agent.cancel({ kind: "hook", reason: PAUSE_CAUSE }, { keepInbox: true });
        send(res, 200, { paused: true, sessionId, turn });
        return true;
      }

      const record = dropExpired(sessionId);
      if (record === undefined) {
        req.resume();
        send(res, 404, errorBody("turn-pause-expired", "no pause point for this session"));
        return true;
      }
      const agents = agentsSeam();
      if (agents === undefined) {
        req.resume();
        send(res, 503, errorBody("unavailable", "Turn control is not installed on this host."));
        return true;
      }
      const agent = agents.get(sessionId);
      if (agent === undefined) {
        paused.delete(sessionId);
        send(res, 404, errorBody("session-not-found", `session "${sessionId}" is not attached`));
        return true;
      }
      const status = typeof agent.status === "string" ? agent.status : agent.phase?.kind;
      if (status === "running") {
        req.resume();
        send(res, 409, errorBody("turn-not-paused", "the agent is already running"));
        return true;
      }
      const turn = record.turn;
      paused.delete(sessionId);
      agent.followup(resumeNote(turn));
      send(res, 200, { resumed: true, sessionId, fromTurn: turn, turn: turn + 1 });
      return true;
    },
  };
}
