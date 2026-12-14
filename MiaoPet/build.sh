#!/bin/zsh
# 编译摸鱼喵桌面宠物为 .app（会变身版 v2.0）
set -e

ROOT="${0:A:h}"
OUT="$ROOT/../摸鱼喵.app"
APP="$OUT/Contents"
MACOS="$APP/MacOS"
RES="$APP/Resources"

echo "==> 清理旧产物"
rm -rf "$OUT"
mkdir -p "$MACOS" "$RES/idle" "$RES/action" "$RES/battle_idle" "$RES/battle_action" "$RES/expression_patches"

echo "==> 编译 Swift"
swiftc -O "$ROOT/Sources/EmotionSystem.swift" "$ROOT/Sources/EmotionVisual.swift" "$ROOT/Sources/main.swift" -o "$MACOS/MiaoPet"

echo "==> 拷贝 Info.plist"
cp "$ROOT/Info.plist" "$APP/Info.plist"

echo "==> 拷贝资源"
cp "$ROOT/Resources/eyes.json" "$RES/eyes.json"
cp "$ROOT/Resources/static.png" "$RES/static.png"
cp "$ROOT/Resources/purr.wav" "$RES/purr.wav"
cp "$ROOT/Resources/meow.wav" "$RES/meow.wav"
if [ -f "$ROOT/Resources/NOTICE.md" ]; then
  cp "$ROOT/Resources/NOTICE.md" "$RES/NOTICE.md"   # 素材权利声明随 App 一起走
fi
cp "$ROOT/Resources/idle/"*.png "$RES/idle/"
cp "$ROOT/Resources/action/"*.png "$RES/action/"
cp "$ROOT/Resources/battle_static.png" "$RES/battle_static.png"
cp "$ROOT/Resources/battle_idle/"*.png "$RES/battle_idle/"
cp "$ROOT/Resources/battle_action/"*.png "$RES/battle_action/"
cp -R "$ROOT/Resources/expression_patches/." "$RES/expression_patches/"

echo "==> 代码签名（ad-hoc，重签整个 bundle）"
# 为什么必须重签：swiftc 链接时会给二进制自动打一个 ad-hoc 签名（linker-signed），
# 但那一步发生时 App 包内还没有任何资源。之后拷进去的 976 张贴片、音效都不在
# 签名范围内，bundle 内容与签名记录不一致，spctl 会报
#   code has no resources but signature indicates they must be present
# 于是浏览器下载（带 com.apple.quarantine）后被 Gatekeeper 判为「已损坏」，
# 用户拿不到「仍要打开」的入口。这里对完整 bundle 重新签名，生成
# Contents/_CodeSignature/CodeResources，让签名自洽；代价是没有开发者身份，
# 首次打开仍需用户手动放行（未公证），但提示会降级为「无法验证开发者」。
codesign --force --deep --sign - "$OUT"
codesign --verify --deep --strict --verbose=2 "$OUT"

echo "==> 校验"
echo "  可执行文件: $(file "$MACOS/MiaoPet" | cut -d: -f2-)"
echo "  摸鱼喵 idle/action 帧数: $(ls "$RES/idle"/*.png | wc -l | tr -d ' ')/$(ls "$RES/action"/*.png | wc -l | tr -d ' ')"
echo "  和平精英喵 idle/action 帧数: $(ls "$RES/battle_idle"/*.png | wc -l | tr -d ' ')/$(ls "$RES/battle_action"/*.png | wc -l | tr -d ' ')"
echo "  表情贴片总数: $(find "$RES/expression_patches" -name '*.png' | wc -l | tr -d ' ')"
echo "  音效: $(ls "$RES"/*.wav | xargs -n1 basename | tr '\n' ' ')"
echo "  应用体积: $(du -sh "$OUT" | cut -f1)"

echo "==> 完成: $OUT"
