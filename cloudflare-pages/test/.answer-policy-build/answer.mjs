// functions/_search.ts
var SearchError = class extends Error {
  constructor(status2, code, stage) {
    super("Search request failed");
    this.status = status2;
    this.code = code;
    this.stage = stage;
  }
  status;
  code;
  stage;
};
function json(body, status2 = 200) {
  return Response.json(body, {
    status: status2,
    headers: { "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff" }
  });
}
function secret(env) {
  const value = env.ZHIHU_ACCESS_SECRET?.trim();
  if (!value || /[\x00-\x1f\x7f]/.test(value) || !env.SEARCH_DB) throw new SearchError(503, 90001);
  return value;
}

// functions/api/answer.ts
var origin = "https://developer.zhihu.com";
var model = "zhida-agent";
var quotaID = "zhida_openai";
var leaseSeconds = 110;
var upstreamTimeout = 85e3;
var quotaAttempts = 3;
var AnswerError = class extends Error {
  constructor(status2, code) {
    super("Answer request failed");
    this.status = status2;
    this.code = code;
  }
  status;
  code;
};
function setting(raw, fallback, min, max) {
  const value = raw === void 0 ? fallback : Number(raw);
  if (!Number.isSafeInteger(value) || value < min || value > max) throw new AnswerError(503, 90001);
  return value;
}
async function question(request) {
  if (!request.headers.get("content-type")?.toLowerCase().startsWith("application/json") || new URL(request.url).search || !request.body) throw new AnswerError(400, 10001);
  const reader = request.body.getReader();
  let length = 0;
  let jsonText = "";
  const decoder = new TextDecoder("utf-8", { fatal: true, ignoreBOM: false });
  try {
    for (; ; ) {
      const { done, value } = await reader.read();
      if (done) break;
      length += value.byteLength;
      if (length > 8192) {
        void reader.cancel().catch(() => {
        });
        throw new AnswerError(413, 10001);
      }
      jsonText += decoder.decode(value, { stream: true });
    }
    const data = JSON.parse(jsonText + decoder.decode());
    const text = typeof data?.question === "string" ? data.question.trim() : "";
    if (!text || Object.keys(data).length !== 1 || [...text].length > 1200 || /[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]/.test(text)) throw new AnswerError(400, 10001);
    return text;
  } catch (error) {
    if (error instanceof AnswerError) throw error;
    throw new AnswerError(400, 10001);
  } finally {
    reader.releaseLock();
  }
}
function status(response) {
  if (response.ok) return;
  if (response.status === 401 || response.status === 403) throw new AnswerError(401, 20001);
  if (response.status === 429) throw new AnswerError(429, 30001);
  throw new AnswerError(502, 90002);
}
function headers(bearer) {
  return {
    Authorization: "Bearer " + bearer,
    "X-Request-Timestamp": String(Math.floor(Date.now() / 1e3)),
    "Content-Type": "application/json"
  };
}
async function reserveSlot(db, token, slots) {
  const [, , reservation] = await db.batch([
    db.prepare("DELETE FROM answer_slots WHERE expires<=unixepoch()"),
    db.prepare(
      "INSERT INTO answer_slots (lease, expires) SELECT ?, unixepoch()+? WHERE (SELECT COUNT(*) FROM answer_slots) < ?"
    ).bind(token, leaseSeconds, slots),
    db.prepare(
      "SELECT COUNT(*) AS n FROM answer_slots HAVING EXISTS(SELECT 1 FROM answer_slots WHERE lease = ?)"
    ).bind(token)
  ]);
  const count = reservation.results[0]?.n;
  if (!count) throw new AnswerError(429, 30001);
  return count;
}
async function renewSlot(db, token) {
  const updated = await db.prepare(
    "UPDATE answer_slots SET expires=unixepoch()+? WHERE lease=? AND expires>unixepoch() RETURNING lease"
  ).bind(leaseSeconds, token).first();
  if (!updated) throw new AnswerError(429, 30001);
}
async function quotaOnce(bearer, signal) {
  const response = await fetch(origin + "/api/v1/quota?APIIDs=" + quotaID, {
    headers: headers(bearer),
    redirect: "manual",
    signal: AbortSignal.any([signal, AbortSignal.timeout(8e3)])
  });
  status(response);
  const payload = await response.json();
  if (payload.Code === 20001) throw new AnswerError(401, 20001);
  if ([30001, 30002, 30003].includes(payload.Code ?? 0)) throw new AnswerError(429, 30001);
  if (payload.Code !== 0 || !Array.isArray(payload.Data)) throw new AnswerError(502, 90002);
  const remaining = payload.Data.find((row) => row?.APIID === quotaID)?.RemainingQuota;
  if (!Number.isSafeInteger(remaining) || remaining < 0) throw new AnswerError(503, 30011);
  return remaining;
}
async function freeQuota(bearer, signal) {
  for (let attempt = 1; ; attempt++) {
    try {
      return await quotaOnce(bearer, signal);
    } catch (failure) {
      const transient = !(failure instanceof AnswerError) || failure.code === 90002;
      if (!transient || attempt >= quotaAttempts || signal.aborted) {
        throw failure instanceof AnswerError && failure.code !== 90002 ? failure : new AnswerError(502, 90002);
      }
      await new Promise((resolve) => setTimeout(resolve, 250 * attempt));
    }
  }
}
function streamAnswer(upstream, abort, bearer, finished, timeout) {
  const reader = upstream.getReader();
  const decoder = new TextDecoder();
  const encoder = new TextEncoder();
  let pending = "";
  let event = [];
  let eventLength = 0;
  let suffix = "";
  let total = 0;
  let hasContent = false;
  let stopped = false;
  function closeReader() {
    clearTimeout(timeout);
    void reader.cancel().catch(() => {
    });
  }
  function process(line, emit) {
    if (line.startsWith("data:")) {
      eventLength += line.length;
      if (eventLength > 262144) throw new Error("Oversized event");
      event.push(line.slice(5).replace(/^ /, ""));
      return false;
    }
    if (line !== "" || event.length === 0) return false;
    const data = event.join("\n");
    event = [];
    eventLength = 0;
    if (data === "[DONE]") {
      if (!hasContent) throw new Error("Empty response");
      if (suffix) emit({ delta: suffix });
      emit({ done: true });
      finished();
      return true;
    }
    const chunk = JSON.parse(data);
    if (chunk?.error) throw new Error("Upstream stream error");
    const choice = chunk?.choices?.find((item) => item.index === 0);
    if (!choice) return false;
    if (choice.finish_reason === "error") throw new Error("Upstream stream error");
    const fragment = choice.delta?.content;
    if (typeof fragment !== "string" || !fragment) return false;
    if (total + fragment.length > 96e3) throw new Error("Answer limit exceeded");
    total += fragment.length;
    hasContent ||= fragment.trim().length > 0;
    const combined = suffix + fragment;
    if (combined.includes(bearer)) throw new Error("Private output");
    let held = Math.min(combined.length, bearer.length - 1);
    while (held > 0 && !bearer.startsWith(combined.slice(-held))) held--;
    let cut = combined.length - held;
    if (cut > 0 && /[\uD800-\uDBFF]/.test(combined[cut - 1])) cut--;
    suffix = combined.slice(cut);
    if (cut > 0) emit({ delta: combined.slice(0, cut) });
    return false;
  }
  const body = new ReadableStream({
    async pull(controller) {
      let emitted = false;
      const emit = (value) => {
        emitted = true;
        controller.enqueue(encoder.encode("data: " + JSON.stringify(value) + "\n\n"));
      };
      try {
        while (!emitted) {
          const part = await reader.read();
          if (stopped) return;
          if (part.done) throw new Error("Incomplete stream");
          pending += decoder.decode(part.value, { stream: true });
          if (pending.length > 524288) throw new Error("Oversized stream buffer");
          let boundary;
          while ((boundary = pending.indexOf("\n")) >= 0) {
            const line = pending.slice(0, boundary).replace(/\r$/, "");
            pending = pending.slice(boundary + 1);
            if (process(line, emit)) {
              controller.close();
              closeReader();
              return;
            }
          }
        }
      } catch {
        if (stopped) return;
        emit({ error: abort.signal.aborted ? 90004 : 90002 });
        controller.close();
        abort.abort();
        closeReader();
      }
    },
    cancel() {
      stopped = true;
      abort.abort();
      closeReader();
    }
  });
  return new Response(body, { headers: {
    "Content-Type": "text/event-stream; charset=utf-8",
    "Cache-Control": "no-store, no-transform",
    "X-Content-Type-Options": "nosniff"
  } });
}
var onRequest = async (context) => {
  const { request, env } = context;
  if (request.method !== "POST") return json({ Code: 10001 }, 405);
  if (env.ZHIHU_ANSWER_ENABLED !== "1" || env.ZHIHU_PROVIDER_FREE_ONLY !== "1") {
    return json({ Code: 90001 }, 503);
  }
  const abort = new AbortController();
  const signal = AbortSignal.any([request.signal, abort.signal]);
  const timeout = setTimeout(() => abort.abort(), upstreamTimeout);
  const lease = crypto.randomUUID();
  const release = () => env.SEARCH_DB.prepare("DELETE FROM answer_slots WHERE lease=?").bind(lease).run();
  let acquired = false;
  let sent = false;
  let handedOff = false;
  try {
    const prompt = await question(request);
    const bearer = secret(env);
    const slots = setting(env.ZHIHU_ANSWER_MAX_CONCURRENCY, 8, 1, 64);
    const inFlight = await reserveSlot(env.SEARCH_DB, lease, slots);
    acquired = true;
    if (await freeQuota(bearer, signal) < inFlight) throw new AnswerError(429, 30011);
    await renewSlot(env.SEARCH_DB, lease);
    if (signal.aborted) throw new AnswerError(504, 90004);
    sent = true;
    const response = await fetch(origin + "/v1/chat/completions", {
      method: "POST",
      redirect: "manual",
      signal,
      headers: { ...headers(bearer), Accept: "text/event-stream" },
      body: JSON.stringify({ model, messages: [{ role: "user", content: prompt }], stream: true })
    });
    status(response);
    if (!response.body || !response.headers.get("Content-Type")?.startsWith("text/event-stream")) {
      throw new AnswerError(502, 90002);
    }
    const output = streamAnswer(response.body, abort, bearer, () => {
      context.waitUntil(release().catch(() => {
      }));
    }, timeout);
    handedOff = true;
    return output;
  } catch (error) {
    if (error instanceof AnswerError) return json({ Code: error.code }, error.status);
    if (signal.aborted) return json({ Code: 90004 }, 504);
    return json({ Code: sent ? 90002 : 90001 }, sent ? 502 : 503);
  } finally {
    if (!handedOff) {
      clearTimeout(timeout);
      abort.abort();
      if (acquired && !sent) context.waitUntil(release().catch(() => {
      }));
    }
  }
};
export {
  onRequest
};
