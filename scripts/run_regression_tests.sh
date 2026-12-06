#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WITH_BUILD=0

for arg in "$@"; do
  case "$arg" in
    --with-build) WITH_BUILD=1 ;;
    -h|--help)
      echo "用法: $0 [--with-build]"
      exit 0
      ;;
    *)
      echo "未知参数: $arg" >&2
      exit 2
      ;;
  esac
done

if [[ "$(uname -s)" != Darwin ]]; then
  echo "Swift 客户端测试需要 macOS。" >&2
  exit 1
fi

echo ""
echo "=== [1/2] 核心 Swift 单元测试回归（V0.2 专注 / V0.4 经济存档 / V0.5 互动 / 手势） ==="
cd "$REPO_ROOT/KanshanPet"
TMP_BIN_DIR="$(mktemp -d /tmp/kanshan-regression-XXXXXX)"
trap 'rm -rf "$TMP_BIN_DIR"' EXIT

echo "-> SearchTests (悬浮计时、独立会话与异步存档)"
xcrun swiftc Sources/SearchPlacement.swift Sources/SearchHover.swift Sources/SearchService.swift Sources/SearchHistory.swift Tests/SearchTests.swift -o "$TMP_BIN_DIR/search-tests"
"$TMP_BIN_DIR/search-tests"

echo "-> SearchResultPresentationTests (摘要、标记清理与原文链接)"
xcrun swiftc Sources/SearchResultPresentation.swift Tests/SearchResultPresentationTests.swift -o "$TMP_BIN_DIR/search-card-tests"
"$TMP_BIN_DIR/search-card-tests"

echo "-> ZhihuSearchServiceTests (官方协议、额度、错误和安全链接)"
xcrun swiftc Sources/SearchService.swift Sources/ZhihuSearchCore.swift Sources/ZhihuAnswerService.swift Sources/ZhihuSearchService.swift Tests/ZhihuSearchServiceTests.swift -o "$TMP_BIN_DIR/zhihu-search-tests"
"$TMP_BIN_DIR/zhihu-search-tests"

echo "-> InteractionTests (V0.5 11动作待机/6分区热区/3级连点)"
xcrun swiftc Sources/PetInteraction.swift Tests/InteractionTests.swift -o "$TMP_BIN_DIR/interaction-tests"
"$TMP_BIN_DIR/interaction-tests"

echo "-> FocusTests (V0.2 专注监督/白名单/1:1回收/5秒静默缓冲)"
xcrun swiftc Sources/FocusCore.swift Tests/FocusTests.swift -o "$TMP_BIN_DIR/focus-tests"
"$TMP_BIN_DIR/focus-tests"

echo "-> GesturesMain (单击/双击/拖拽/右键手势判定)"
xcrun swiftc Sources/Gestures.swift Tests/GesturesMain.swift -o "$TMP_BIN_DIR/gestures-tests"
"$TMP_BIN_DIR/gestures-tests"

echo "-> EconomyTests (V0.4 养成经济/商店/投喂/小屋舒适度/旧存档迁移)"
xcrun swiftc Sources/FocusCore.swift Sources/EconomyCore.swift Tests/EconomyTests.swift -o "$TMP_BIN_DIR/economy-tests"
"$TMP_BIN_DIR/economy-tests"

echo "-> CollectionTests (V0.6 收集图鉴/动画池门控/购买防重扣/成就与隐藏互动/预览隔离/旧存档补录)"
xcrun swiftc Sources/FocusCore.swift Sources/EconomyCore.swift Sources/PetInteraction.swift Sources/CollectionCore.swift Tests/CollectionTests.swift -o "$TMP_BIN_DIR/collection-tests"
"$TMP_BIN_DIR/collection-tests"

echo ""
if [[ "$WITH_BUILD" == "1" ]]; then
  echo "=== [2/2] macOS Release & Debug 双构建校验 ==="
  ./build.sh release
  ./build.sh debug
  echo "[PASS] Release 与 Debug 应用包构建及签名校验均通过。"
else
  echo "=== [2/2] 跳过全量应用构建（如需验证全量编译，请加参数 --with-build） ==="
fi

echo ""
echo "✅ 所有已选自动化回归测试全部通过！"
