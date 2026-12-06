# 搜索、直答与专注语义判断

Cloudflare Pages Functions 提供 `/api/search`、`/api/answer`、`/api/health`、额度检查与 `/api/focus-judge`。D1 绑定名为 `SEARCH_DB`，迁移按文件名顺序执行。

```sh
npm ci
npm run check
node --test test/*.test.mjs
cp wrangler.example.jsonc wrangler.jsonc
cp .dev.vars.example .dev.vars
```

如需向自己的环境部署，先创建独立 Pages 项目和 D1，填入自己的项目名、数据库名与 ID，再将 `migrations/` 应用于该数据库。当地开发使用 `.dev.vars`，部署时通过 Pages Secrets 注入 `ZHIHU_ACCESS_SECRET`。Cloudflare API Token 由 CLI 或 CI 的凭证机制管理。

示例默认关闭知乎搜索和直答的上游调用。部署者应按自己账号的额度与计费策略确认免费保护，再启用 `ZHIHU_PROVIDER_FREE_ONLY` 和 `ZHIHU_ANSWER_ENABLED`。客户端仅接收自己的开发 Pages HTTPS 端点。

[Cloudflare Pages 绑定文档](https://developers.cloudflare.com/pages/functions/bindings/)

语义防摸鱼使用自己的 Workers AI 绑定 `AI`。客户端根据开发 Pages 的搜索地址推导同域的 `/api/focus-judge`。缺少开发地址、网络失败或超时时，客户端使用原白名单判断。该接口仅向模型传入任务名、网页域名和标题。
