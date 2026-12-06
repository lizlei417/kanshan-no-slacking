import { json, type Env } from "../_search";

interface FocusJudgeEnv extends Env {
  AI?: FocusJudgeBinding;
}

interface JudgeInput {
  task: string;
  host: string;
  title: string;
}

interface JudgeResult {
  verdict: "study" | "slack";
  reason: string;
  bubble: string;
}

const PRIMARY_MODEL = "@cf/meta/llama-3.3-70b-instruct-fp8-fast";
const FALLBACK_MODEL = "@cf/meta/llama-3.1-8b-instruct-fast";

type JudgeModel = typeof PRIMARY_MODEL | typeof FALLBACK_MODEL;

interface FocusJudgeBinding {
  run(model: JudgeModel, input: {
    messages: { role: "system" | "user"; content: string }[];
    max_tokens: number;
    temperature: number;
  }): Promise<unknown>;
}

const SYSTEM_PROMPT = [
  "你是桌面专注陪伴伙伴「刘看山」的 AI 语义监督大脑。",
  "请根据用户的「专注任务」与当前打开的「网页域名、网页标题」，判断用户此刻是在围绕任务学习/查阅资料，还是在摸鱼分心。",
  "判定原则：",
  "1. 内容与当前任务直接相关，或属于通用工具/查词/文档/代码/学术/教程/笔记/AI问答辅助，判为 \"study\"。",
  "2. 即使在 B站/知乎/YouTube/小红书/微博 等综合平台上，只要标题明确属于该任务的课程、教程、技术文章、真题讲解或资料查询，判为 \"study\"；若标题为娱乐、八卦、搞笑、游戏、美食、购物、热搜、首页信息流（如“哔哩哔哩 (゜-゜)つロ 干杯~”、“首页 - 知乎”、“微博”）、或与任务明显无关的视频/帖子，判为 \"slack\"。",
  "3. 若标题空白或信息不足以确定相关，保守判为 \"slack\"。",
  "只输出严格合法的单行 JSON，不要任何 Markdown 代码块或多余文字：",
  "{\"verdict\":\"study\"|\"slack\",\"reason\":\"6到14字中文简短说明\",\"bubble\":\"18字内刘看山温和拟人口吻一句话\"}"
].join("\n");

function cleanField(raw: unknown, maxLen: number): string {
  if (typeof raw !== "string") return "";
  const cleaned = raw.replace(/[\x00-\x1f\x7f]/g, " ").replace(/\s+/g, " ").trim();
  return [...cleaned].slice(0, maxLen).join("");
}

async function parseInput(request: Request): Promise<JudgeInput | null> {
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
    const task = cleanField(data.task, 120);
    const host = cleanField(data.host, 120).toLowerCase();
    const title = cleanField(data.title, 220);
    if (!task || !host || !title) return null;
    return { task, host, title };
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

function parseVerdict(raw: string): JudgeResult | null {
  const start = raw.indexOf("{");
  const end = raw.lastIndexOf("}");
  if (start < 0 || end <= start) return null;
  try {
    const parsed = JSON.parse(raw.slice(start, end + 1)) as Record<string, unknown>;
    const verdict = parsed.verdict === "study" ? "study" : parsed.verdict === "slack" ? "slack" : null;
    if (!verdict) return null;
    const reason = cleanField(parsed.reason, 24) || (verdict === "study" ? "与当前任务相关" : "疑似与当前任务无关");
    const bubble = cleanField(parsed.bubble, 36) || (
      verdict === "study" ? "认真查资料中，AI 自动放行啦～" : "这好像和当前任务不太相关，先回来吧～"
    );
    return { verdict, reason, bubble };
  } catch {
    return null;
  }
}

async function runModel(ai: FocusJudgeBinding, model: JudgeModel, input: JudgeInput): Promise<JudgeResult | null> {
  const prompt = `当前专注任务：${input.task}\n网页域名：${input.host}\n网页标题：${input.title}`;
  const rawOutput = await ai.run(model, {
    messages: [
      { role: "system", content: SYSTEM_PROMPT },
      { role: "user", content: prompt },
    ],
    max_tokens: 96,
    temperature: 0,
  });
  return parseVerdict(extractText(rawOutput));
}

export const onRequest: PagesFunction<FocusJudgeEnv> = async ({ request, env }) => {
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
          verdict: result.verdict,
          reason: result.reason,
          bubble: result.bubble,
        });
      }
    } catch {
      // Fall through to secondary lightweight model
    }
  }
  return json({ Code: 90002 }, 502);
};
