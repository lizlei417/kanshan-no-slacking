interface HotItem {
  rank: number;
  id: string;
  title: string;
  url: string;
  heat: string;
  answers: number;
  followers: number;
  badge: "爆" | "热" | "新" | "";
}

function classifyBadge(rank: number, heat: string, isNew: boolean): "爆" | "热" | "新" | "" {
  const num = parseInt(heat.replace(/[^\d]/g, ""), 10) || 0;
  if (rank === 1 || num >= 800) return "爆";
  if (isNew) return "新";
  if (rank <= 5 || num >= 150) return "热";
  return "";
}

export const onRequestGet: PagesFunction = async (context) => {
  const url = new URL(context.request.url);
  const rawLimit = Number(url.searchParams.get("limit") ?? "10");
  const limit = Number.isFinite(rawLimit) ? Math.min(20, Math.max(1, Math.floor(rawLimit))) : 10;

  try {
    const upstream = await fetch(`https://api.zhihu.com/topstory/hot-list?limit=${limit}`, {
      signal: AbortSignal.timeout(6500),
      headers: {
        "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36",
        Accept: "application/json",
      },
    });
    if (!upstream.ok) {
      return Response.json({ Code: 502, Message: "upstream_error", items: [] }, { status: 502 });
    }
    const rawText = await upstream.text();
    // Preserve 19-digit integer IDs as strings before JSON.parse to prevent IEEE-754 rounding
    const safeText = rawText.replace(/"id"\s*:\s*(\d{16,})/g, '"id":"$1"');
    const body = JSON.parse(safeText) as { data?: Array<Record<string, unknown>> };
    const list = Array.isArray(body.data) ? body.data : [];
    const items: HotItem[] = [];

    for (let i = 0; i < list.length && items.length < limit; i++) {
      const entry = list[i] ?? {};
      const target = (entry.target as Record<string, unknown>) ?? {};
      const id = String(target.id ?? "").trim();
      const title = String(target.title ?? "").trim();
      if (!title) continue;
      const heat = String(entry.detail_text ?? "").trim();
      const answers = Number(target.answer_count ?? 0) || 0;
      const followers = Number(target.follower_count ?? 0) || 0;
      const isNew = Boolean(entry.debut);
      const targetType = String(target.type ?? "question");
      const itemUrl = id
        ? (targetType === "article"
            ? `https://zhuanlan.zhihu.com/p/${id}`
            : `https://www.zhihu.com/question/${id}`)
        : "https://www.zhihu.com/hot";
      const rank = items.length + 1;
      items.push({
        rank,
        id: id || String(rank),
        title,
        url: itemUrl,
        heat,
        answers,
        followers,
        badge: classifyBadge(rank, heat, isNew),
      });
    }

    return Response.json(
      { Code: 0, updated_at: Math.floor(Date.now() / 1000), items },
      {
        status: 200,
        headers: {
          "Cache-Control": "public, max-age=300",
          "X-Content-Type-Options": "nosniff",
        },
      }
    );
  } catch {
    return Response.json({ Code: 504, Message: "timeout", items: [] }, { status: 504 });
  }
};
