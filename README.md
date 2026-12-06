# 看山不摸鱼 · macOS V0.7.6

看山不摸鱼是少年先锋队为知乎黑客松第三季开发的原生 macOS 桌面陪伴工具。刘看山陪你专注，完成学习任务后获得奖励，用于投喂、布置小屋和收集动作。

[产品官网](https://kanshan-no-slacking.pages.dev/) · [V0.7.6 正式发行](https://github.com/lizlei417/kanshan-no-slacking-releases/releases/tag/v0.7.6) · [下载通用 ZIP](https://github.com/lizlei417/kanshan-no-slacking-releases/releases/download/v0.7.6/Kanshan-No-Slacking-v0.7.6-macOS-Universal.zip) · [SHA-256 校验文件](https://github.com/lizlei417/kanshan-no-slacking-releases/releases/download/v0.7.6/Kanshan-No-Slacking-v0.7.6-macOS-Universal.zip.sha256)

正式安装包支持 Apple 芯片和 Intel，最低 macOS 13。ZIP 解压后将 App 拖进「应用程序」。当前安装包采用 ad hoc 签名，首次启动请参阅 [Apple 的打开应用指引](https://support.apple.com/zh-hk/102445)。

## 公开源码与安装包

本仓库公开用于知乎黑客松参赛评审及技术展示。源码以 macOS V0.7.6 正式发行提交 `2c51ee3` 为基线。

- 公开快照提供 macOS 客户端和后端源码、测试及开发配置示例，可直接检查源码并运行无素材测试。源码构建需要自行准备获授权的兼容运行资源与独立开发服务。V0.7.6 进入桌面需要完成知乎授权登录。
- 官网正式安装包已包含参赛应用的运行资源，包括桌宠画面、UI、共学场景与图标，可直接下载体验。公开仓库不提供这些素材，也不提供角色原图、衍生动画、生产配置或安装包文件。

## 功能

| 功能 | 使用方式 |
| --- | --- |
| 桌宠陪伴 | 透明桌面窗口支持拖动、点击不同部位和主题切换 |
| 专注监督 | 支持纯计时、应用白名单与 Chrome 网站白名单。分心暂停主计时，回到白名单后逐秒回收分心值。可在网站监督中使用 AI 语义判断 |
| 小屋养成 | 专注结算奖励看山币与经验，可购买食物、家具和装饰，收集桌宠动作 |
| 问问看山 | 运行时可通过独立服务连接知乎站内搜索、全网搜索和流式 AI 直答，悬停卡片可一键进入知乎 |
| 知乎账号与共学 | 知乎 OAuth 登录后可邀请好友、加入自习室、查看共学状态并使用账号云存档 |
| AI 学伴 | 从好友列表进入与 AI 同桌的自习室，支持三种性格、递纸条聊天和专注状态互动 |

## 技术架构

```mermaid
flowchart LR
    Mac["原生 macOS · Swift / AppKit / SwiftUI"]
    Local["设备本地 · 专注、养成、布局、图鉴"]
    Search["Cloudflare Pages Functions + D1"]
    Study["Supabase Edge Functions + PostgreSQL"]
    AI["Cloudflare Workers AI · 网页语义判断与 AI 学伴"]
    Zhihu["知乎开放平台"]
    Mac --> Local
    Mac -->|"站内、全网、直答、网页语义判断、AI 学伴"| Search
    Search --> AI
    Mac -->|"OAuth、共学、账号存档"| Study
    Search --> Zhihu
    Study --> Zhihu
```

- macOS 端本地运行桌宠、专注和养成。网站监督通过 macOS Apple Events 查询 Chrome 活动标签页。已有账号使用系统钥匙串保存本地会话。
- 搜索与直答在 Cloudflare 上调用知乎服务，D1 协调用量和在途请求。语义防摸鱼由 Pages Functions 调用 Workers AI，仅发送任务名、网页域名和标题。原白名单继续优先判定，网络异常时回退白名单规则。
- AI 学伴通过独立开发 Pages 的 AI 路由处理纸条与专注互动。未配置服务或请求失败时，客户端使用内置回复。
- 共学和账号存档使用 Supabase Auth、Realtime、Edge Functions 与 Postgres。存档按账号隔离，使用版本号、写入租约与幂等请求处理同步。搜索内容和钥匙串数据不进入账号云存档。

## 目录

| 路径 | 内容 |
| --- | --- |
| `KanshanPet/Sources/` | Swift 客户端、搜索、OAuth 客户端、账号存档和共学 |
| `KanshanPet/Config/` | 经济、图鉴和搜索模式配置 |
| `KanshanPet/Tests/` | 本地逻辑、协议及客户端测试 |
| `cloudflare-pages/` | Pages Functions、D1 迁移、搜索与直答、网页语义判断、AI 学伴 |
| `backend/` | Edge Functions、Postgres 迁移、共学协议与合同测试 |
| `scripts/` | Mac 本地回归入口 |

## 从源码验证

在安装了 Xcode Command Line Tools 的 Mac 上可直接编译检查源码，并运行核心用例。服务端用例使用 Node.js 24 和锁定依赖。

```sh
(cd KanshanPet && xcrun swiftc -target "$(uname -m)-apple-macos13.0" -typecheck Sources/*.swift)
./scripts/run_regression_tests.sh
(cd cloudflare-pages && npm ci && npm run check && node --test test/*.test.mjs)
(cd backend && npm ci && npm test)
```

## 从源码构建 Mac 应用

准备已获使用许可、与 V0.7.6 运行清单兼容的桌宠及共学资源。桌宠资源根目录包含 `manifest.json`、动画帧、效果和 UI 目录。共学资源根目录包含 `manifest.json` 和场景帧。使用 Python 3 处理已准备好的优化资源。仅从高清原始包转换时需要另装 Pillow。

```sh
cp .env.example .env
# 编辑 .env，填入授权素材路径。图标和自有开发服务可选。
set -a
. ./.env
set +a
./KanshanPet/build.sh release
```

构建输出位于 `KanshanPet/dist/`，使用独立开发版应用标识。源码快照不分发配套素材。评委可以先运行无素材测试，或用官网下载的正式发行包体验完整功能。开发服务配置见 [Cloudflare Pages](cloudflare-pages/README.md) 和 [Supabase 后端](backend/README.md)。

## 更新记录

- **V0.7.6** 更新桌宠的日常、监督和结算气泡，在「问问看山」悬停卡片增加「进入知乎」快捷入口。
- **V0.7.5** 新增内置 AI 学伴、三种性格、递纸条聊天和专注互动。
- **V0.7.4** 加入 Chrome 网页语义判断，显示 AI 放行或分心提示。判断结果按任务会话缓存，配置缺失、网络异常或超时时回退白名单规则。
- **V0.7.3** 修复桌面刘看山的悬停搜索框及监听恢复问题。
- **V0.7.2** 移除跳过登录入口。
- **V0.7.1** 新增账号云存档和旧存档导入，上线知乎站内搜索、全网搜索和 AI 直答。

## 权利与署名

本仓库供参赛评审及技术展示。源码及其他内容所涉权利归各自权利人所有。目前未授予项目级开源许可证。第三方依赖沿用各自的许可条款。刘看山角色、知乎标识及相关视觉与衍生素材保留各自权利。[源码与素材授权说明](docs/RIGHTS.md) · [第三方依赖与许可证](THIRD_PARTY_NOTICES.md)
