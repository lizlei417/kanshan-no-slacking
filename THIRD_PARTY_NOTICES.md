# 第三方依赖与许可证

源码快照不包含 `node_modules`、第三方二进制、Apple SDK、字体或媒体包。依赖按原许可证由各自上游提供。重新分发依赖、二进制或其修改版时，应保留对应许可证和上游要求的版权通知。

## 直接依赖

| 用途 | 依赖 | 上游许可 |
| --- | --- | --- |
| macOS 客户端 | Swift / Apple SDK（AppKit、SwiftUI、Security 等） | 按工具链和 Apple SDK 各自条款使用 |
| 可选高清素材转换 | Pillow | HPND；上游组件另有条款 |
| Pages 工具链 | Wrangler、Cloudflare Workers Types | MIT OR Apache-2.0 |
| Pages 工具链 | TypeScript | Apache-2.0 |
| Pages 测试工具 | esbuild | MIT |
| Supabase 合同测试 | PGlite | Apache-2.0 |
| Supabase 合同测试 | Ajv、ajv-formats | MIT |

Cloudflare 与 Supabase 平台各自适用服务条款。PGlite 测试依赖不随客户端分发。Wrangler 的可选平台依赖包含 Sharp / libvips，部分声明含 LGPL-3.0-or-later。项目仅声明并通过上游包管理器解析这些工具依赖。

## 锁文件许可证清单

以下汇总包括可选的其他系统或架构包。许可证表达式来自各自 npm 锁文件，完整包名、版本与来源记录在 `package-lock.json`。

| 锁文件 | SPDX 表达式 | 条目 |
| --- | --- | ---: |
| `cloudflare-pages` | `0BSD` | 1 |
| `cloudflare-pages` | `Apache-2.0` | 42 |
| `cloudflare-pages` | `Apache-2.0 AND LGPL-3.0-or-later` | 3 |
| `cloudflare-pages` | `Apache-2.0 AND LGPL-3.0-or-later AND MIT` | 1 |
| `cloudflare-pages` | `BSD-2-Clause` | 2 |
| `cloudflare-pages` | `BSD-3-Clause` | 1 |
| `cloudflare-pages` | `CC0-1.0` | 1 |
| `cloudflare-pages` | `ISC` | 1 |
| `cloudflare-pages` | `LGPL-3.0-or-later` | 10 |
| `cloudflare-pages` | `MIT` | 88 |
| `cloudflare-pages` | `MIT OR Apache-2.0` | 5 |
| `backend` | `Apache-2.0` | 1 |
| `backend` | `BSD-3-Clause` | 1 |
| `backend` | `MIT` | 5 |

[Wrangler](https://github.com/cloudflare/workers-sdk) · [TypeScript](https://github.com/microsoft/TypeScript) · [esbuild](https://github.com/evanw/esbuild) · [PGlite](https://github.com/electric-sql/pglite) · [Ajv](https://github.com/ajv-validator/ajv) · [Pillow](https://github.com/python-pillow/Pillow) · [libvips](https://github.com/libvips/libvips)
