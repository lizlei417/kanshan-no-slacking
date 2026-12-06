# 共学与账号后端

`supabase/functions/co-study` 管理认证会话、好友与共学房间。`zhihu-oauth` 负责发起授权、交换一次性授权码和建立 Supabase 会话。SQL 迁移定义了用户映射、房间、场景权益及版本化云存档。

```sh
npm ci
npm test
```

合同测试使用模拟请求和本地 PGlite，测试凭证为合成值。用 Supabase CLI 与 Docker 可启动独立本地环境，再按 `supabase/migrations/` 顺序应用迁移。本地端口见 `supabase/config.toml`。Mac 客户端的完整联网联调需要自己的 Supabase HTTPS 项目和知乎 OAuth 应用。将该 Edge Function 的 HTTPS 回调地址登记到自己的知乎应用。

`.env.example` 列出运行时所需变量。Supabase 管理密钥和知乎 OAuth App Key 仅供服务端。客户端使用项目 HTTPS 地址与 publishable 或旧版 anon key，行级权限由后端控制。[Supabase 密钥文档](https://supabase.com/docs/guides/getting-started/api-keys)
