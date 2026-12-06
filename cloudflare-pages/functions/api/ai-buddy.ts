import { json, type Env } from "../_search";

interface BuddyEnv extends Env {
  AI?: BuddyBinding;
}

type Persona = "gentle" | "strict" | "funny";
type Trigger =
  | "greet"
  | "chat"
  | "poke"
  | "phrase"
  | "emote"
  | "focus_start"
  | "distracted"
  | "refocus"
  | "milestone"
  | "completed"
  | "persona_switch";

interface BuddyInput {
  persona: Persona;
  trigger: Trigger;
  userText: string;
  focusPhase: string;
  focusMinutes: number;
  taskName: string;
}

interface BuddyResult {
  reply: string;
  emote: string;
  poke: boolean;
}

const PRIMARY_MODEL = "@cf/meta/llama-3.3-70b-instruct-fp8-fast";
const FALLBACK_MODEL = "@cf/meta/llama-3.1-8b-instruct-fast";

type BuddyModel = typeof PRIMARY_MODEL | typeof FALLBACK_MODEL;

interface BuddyBinding {
  run(model: BuddyModel, input: {
    messages: { role: "system" | "user"; content: string }[];
    max_tokens: number;
    temperature: number;
  }): Promise<unknown>;
}

const VALID_EMOTES = new Set([
  "emote.cheer",
  "emote.spark",
  "emote.wave",
  "emote.rest",
  "emote.blush",
  "emote.applause",
  "emote.heart",
  "emote.sleepy",
  "emote.sad",
  "emote.celebrate",
  "emote.peek",
  "emote.remind",
  "emote.well_done",
  "emote.flower",
]);

const VALID_PERSONAS = new Set<Persona>(["gentle", "strict", "funny"]);
const VALID_TRIGGERS = new Set<Trigger>([
  "greet",
  "chat",
  "poke",
  "phrase",
  "emote",
  "focus_start",
  "distracted",
  "refocus",
  "milestone",
  "completed",
  "persona_switch",
]);

const PERSONA_PROMPT: Record<Persona, string> = {
  gentle: "性格：温柔学伴「看山同桌」。语气温和治愈、轻声鼓励、细腻贴心，像在图书馆安静陪读的好朋友。",
  strict: "性格：严厉学霸「督学山」。节奏利落、轻微毒舌但真心为你好、专治拖延摸鱼，擅长用简短有力的话把人拉回正轨。",
  funny: "性格：搞笑搭子「摸鱼克星」。幽默活泼、爱接梗和抖机灵，学累时能用一句俏皮话把人逗笑继续坚持。",
};

const TRIGGER_DESC: Record<Trigger, string> = {
  greet: "用户刚刚邀请你进入双人自习室，简短打个招呼并准备一起学习。",
  chat: "用户在自习室给你递了一张纸条/发来一句话，请自然、有温度地回复对方，并顺带给一点学习陪伴或小建议。",
  poke: "用户刚刚在桌边轻轻戳了戳你，请自然接招回应。",
  phrase: "用户在自习室发来一句快捷短语，请自然回应。",
  emote: "用户在自习室发来一个手绘表情，请配合这个情绪回应。",
  focus_start: "用户刚刚开启了新一轮专注任务，请陪对方同步开卷并打气。",
  distracted: "系统检测到用户专注期间走神分心了，请温和或俏皮地督促对方回到任务。",
  refocus: "用户刚才走神后及时回到了学习状态，请夸夸对方及时收心。",
  milestone: "用户已经连续稳稳专注了一段时间，请悄悄递上一句阶段鼓励。",
  completed: "用户刚刚顺利完成了本轮专注任务，请热情鼓掌庆祝。",
  persona_switch: "用户刚刚把你切换成了当前这个性格人设，用符合新性格的一句话报到亮相。",
};

function clean(raw: unknown, maxLen: number): string {
  if (typeof raw !== "string") return "";
  const s = raw.replace(/[\x00-\x1f\x7f]/g, " ").replace(/\s+/g, " ").trim();
  return [...s].slice(0, maxLen).join("");
}

async function parseInput(request: Request): Promise<BuddyInput | null> {
  if (!request.headers.get("content-type")?.toLowerCase().startsWith("application/json")) return null;
  if (new URL(request.url).search || !request.body) return null;
  const reader = request.body.getReader();
  const decoder = new TextDecoder("utf-8", { fatal: true, ignoreBOM: false });
  let length = 0;
  let text = "";
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      length += value.byteLength;
      if (length > 2_048) {
        void reader.cancel().catch(() => {});
        return null;
      }
      text += decoder.decode(value, { stream: true });
    }
    const data = JSON.parse(text + decoder.decode()) as Record<string, unknown>;
    if (!data || typeof data !== "object" || Array.isArray(data)) return null;
    const rawPersona = clean(data.persona, 20) as Persona;
    const rawTrigger = clean(data.trigger, 30) as Trigger;
    const persona: Persona = VALID_PERSONAS.has(rawPersona) ? rawPersona : "gentle";
    const trigger: Trigger = VALID_TRIGGERS.has(rawTrigger) ? rawTrigger : "chat";
    const userText = clean(data.user_text, 140);
    const focusPhase = clean(data.focus_phase, 24) || "ready";
    const rawMin = typeof data.focus_minutes === "number" ? data.focus_minutes : 0;
    const focusMinutes = Number.isFinite(rawMin) ? Math.max(0, Math.min(480, Math.round(rawMin))) : 0;
    const taskName = clean(data.task_name, 60);
    return { persona, trigger, userText, focusPhase, focusMinutes, taskName };
  } catch {
    return null;
  } finally {
    reader.releaseLock();
  }
}

function extractText(output: unknown): string {
  if (!output || typeof output !== "object") return "";
  const obj = output as Record<string, unknown>;
  if (typeof obj.response === "string") return obj.response;
  if (obj.response && typeof obj.response === "object") return JSON.stringify(obj.response);
  const choices = obj.choices;
  if (Array.isArray(choices) && choices.length > 0) {
    const msg = (choices[0] as Record<string, unknown>)?.message as Record<string, unknown> | undefined;
    if (typeof msg?.content === "string") return msg.content;
  }
  return "";
}

function defaultEmote(trigger: Trigger): string {
  switch (trigger) {
    case "greet": return "emote.wave";
    case "focus_start": return "emote.cheer";
    case "distracted": return "emote.remind";
    case "refocus": return "emote.spark";
    case "milestone": return "emote.heart";
    case "completed": return "emote.celebrate";
    case "poke": return "emote.peek";
    case "persona_switch": return "emote.spark";
    default: return "emote.cheer";
  }
}

function parseReply(raw: string, trigger: Trigger): BuddyResult | null {
  const start = raw.indexOf("{");
  const end = raw.lastIndexOf("}");
  if (start < 0 || end <= start) return null;
  try {
    const parsed = JSON.parse(raw.slice(start, end + 1)) as Record<string, unknown>;
    const reply = clean(parsed.reply, 34);
    if (!reply) return null;
    const rawEmote = clean(parsed.emote, 30);
    const emote = VALID_EMOTES.has(rawEmote) ? rawEmote : defaultEmote(trigger);
    const poke = parsed.poke === true || trigger === "distracted";
    return { reply, emote, poke };
  } catch {
    return null;
  }
}

async function runModel(ai: BuddyBinding, model: BuddyModel, input: BuddyInput): Promise<BuddyResult | null> {
  const system = [
    "你是《看山不摸鱼》双人自习室里的 AI 学习同桌（刘看山形象）。",
    PERSONA_PROMPT[input.persona],
    "要求：",
    "1. 回复必须控制在 26 个汉字以内，口语自然、像真实同桌递小纸条，不要长篇大论，不要说“作为AI”。",
    "2. 结合用户当前的专注状态、任务名和发来的内容作答，避免生硬模板感。",
    "3. 从以下列表中选一个最贴切的表情 ID：emote.cheer, emote.spark, emote.wave, emote.rest, emote.blush, emote.applause, emote.heart, emote.sleepy, emote.sad, emote.celebrate, emote.peek, emote.remind, emote.well_done, emote.flower。",
    "4. 只输出严格合法的单行 JSON，不要 Markdown 代码块或多余解释：",
    "{\"reply\":\"26字内中文同桌回复\",\"emote\":\"emote.xxx\",\"poke\":false}"
  ].join("\n");

  const lines = [
    `场景：${TRIGGER_DESC[input.trigger]}`,
    `用户当前状态：${input.focusPhase}（本轮已学约 ${input.focusMinutes} 分钟）`,
  ];
  if (input.taskName) lines.push(`用户当前任务：${input.taskName}`);
  if (input.userText) lines.push(`用户刚发的互动/纸条：${input.userText}`);

  const rawOutput = await ai.run(model, {
    messages: [
      { role: "system", content: system },
      { role: "user", content: lines.join("\n") },
    ],
    max_tokens: 96,
    temperature: 0.7,
  });
  return parseReply(extractText(rawOutput), input.trigger);
}

export const onRequest: PagesFunction<BuddyEnv> = async ({ request, env }) => {
  if (request.method !== "POST") return json({ Code: 10001 }, 405);
  if (!env.AI) return json({ Code: 90001 }, 503);

  const input = await parseInput(request);
  if (!input) return json({ Code: 10001 }, 400);

  for (const model of [PRIMARY_MODEL, FALLBACK_MODEL] as const) {
    try {
      const result = await runModel(env.AI, model, input);
      if (result) {
        return json({
          Code: 0,
          reply: result.reply,
          emote: result.emote,
          poke: result.poke,
        });
      }
    } catch {
      // Fall through to fast fallback model
    }
  }
  return json({ Code: 90002 }, 502);
};
