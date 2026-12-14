#!/usr/bin/env bash
#
# 手机包安装器 构建脚本
# 用法：bash build.sh [--debug]
# 内置工具来源可用环境变量覆盖：HDC_SOURCE / LIBUSB_SOURCE / ADB_SOURCE
#
# 流程：SwiftPM 编译 -> 组装 .app 包 -> 内置 hdc/adb/libusb -> 写入 Info.plist -> ad-hoc 签名
# 产物：dist/手机包安装器.app
#
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT_DIR"

APP_NAME="手机包安装器"
EXECUTABLE_NAME="MobileInstaller"
CONFIGURATION="release"

if [[ "${1:-}" == "--debug" ]]; then
    CONFIGURATION="debug"
fi

DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"

echo "==> 工程目录: $ROOT_DIR"
echo "==> 构建配置: $CONFIGURATION"

# 编译期可选用完整 Xcode 工具链（仅影响本机构建，运行期不需要 Xcode）
if [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
    export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
    echo "==> DEVELOPER_DIR=${DEVELOPER_DIR}（仅构建期使用）"
else
    echo "==> 未检测到 Xcode，使用默认 Command Line Tools 构建（不影响运行期）"
fi

SWIFT_BIN="$(xcrun --find swift)"
echo "==> Swift: $SWIFT_BIN"
"$SWIFT_BIN" --version | head -n 1

echo "==> 开始编译"
"$SWIFT_BIN" build -c "$CONFIGURATION" --product "$EXECUTABLE_NAME"

BIN_DIR="$("$SWIFT_BIN" build -c "$CONFIGURATION" --show-bin-path)"
BIN_PATH="$BIN_DIR/$EXECUTABLE_NAME"
if [[ ! -f "$BIN_PATH" ]]; then
    echo "构建失败：未找到可执行文件 $BIN_PATH" >&2
    exit 1
fi

echo "==> 组装应用包: $APP_BUNDLE"
rm -rf "$APP_BUNDLE"
mkdir -p "$CONTENTS_DIR/MacOS" "$CONTENTS_DIR/Resources"
cp "$BIN_PATH" "$CONTENTS_DIR/MacOS/$EXECUTABLE_NAME"
chmod +x "$CONTENTS_DIR/MacOS/$EXECUTABLE_NAME"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"
printf 'APPL????' > "$CONTENTS_DIR/PkgInfo"

# 应用图标：AppIcon.icns 由 Resources/AppIcon.svg 渲染生成
if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
    cp "$ROOT_DIR/Resources/AppIcon.icns" "$CONTENTS_DIR/Resources/AppIcon.icns"
    echo "    图标: AppIcon.icns（源自 AppIcon.svg）"
else
    echo "==> 警告：缺少 Resources/AppIcon.icns，将使用系统默认图标"
fi

# 语言本地化目录（若存在）
for lproj in "$ROOT_DIR/Resources"/*.lproj; do
    if [[ -d "$lproj" ]]; then
        cp -R "$lproj" "$CONTENTS_DIR/Resources/"
    fi
done

# ---------------------------------------------------------------------------
# 内置工具链：把 hdc / libusb_shared.dylib / adb 复制进 Contents/Resources/bin
# 目标：全新 macOS（无 Xcode、无 DevEco、无 Android SDK）安装后即可直接使用
# ---------------------------------------------------------------------------
RES_BIN="$CONTENTS_DIR/Resources/bin"
mkdir -p "$RES_BIN"

copy_tool() {
    local src="$1"
    local dst="$2"
    if [[ ! -f "$src" ]]; then
        echo "错误：找不到内置工具来源 $src" >&2
        echo "      可通过环境变量 HDC_SOURCE / LIBUSB_SOURCE / ADB_SOURCE 指定来源路径" >&2
        exit 1
    fi
    cp -f "$src" "$dst"
    chmod +x "$dst"
    chmod 755 "$dst"
    # 清理隔离/扩展属性，避免 Gatekeeper 阻止内置二进制执行
    xattr -c "$dst" 2>/dev/null || true
    xattr -dr com.apple.quarantine "$dst" 2>/dev/null || true
    echo "    内置 $(basename "$dst")  <-  $src"
}

# 来源优先级：环境变量 > 工程内 Vendor/bin（工程自包含）> 本机已安装的 SDK
VENDOR_BIN="$ROOT_DIR/Vendor/bin"
pick_source() {
    local env_value="$1"
    local vendor_file="$2"
    local default_path="$3"
    if [[ -n "$env_value" && -f "$env_value" ]]; then
        printf '%s' "$env_value"
    elif [[ -f "$vendor_file" ]]; then
        printf '%s' "$vendor_file"
    else
        printf '%s' "$default_path"
    fi
}

HDC_SOURCE="$(pick_source "${HDC_SOURCE:-}" "$VENDOR_BIN/hdc" "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc")"
LIBUSB_SOURCE="$(pick_source "${LIBUSB_SOURCE:-}" "$VENDOR_BIN/libusb_shared.dylib" "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/libusb_shared.dylib")"
ADB_SOURCE="$(pick_source "${ADB_SOURCE:-}" "$VENDOR_BIN/adb" "/opt/homebrew/Caskroom/android-platform-tools/37.0.1/platform-tools/adb")"

if [[ ! -f "$ADB_SOURCE" ]]; then
    # 兜底：从 PATH 或 Android SDK 中寻找 adb
    FOUND_ADB="$(command -v adb || true)"
    if [[ -z "$FOUND_ADB" && -x "$HOME/Library/Android/sdk/platform-tools/adb" ]]; then
        FOUND_ADB="$HOME/Library/Android/sdk/platform-tools/adb"
    fi
    if [[ -n "$FOUND_ADB" ]]; then
        ADB_SOURCE="$(cd "$(dirname "$FOUND_ADB")" && pwd)/$(basename "$FOUND_ADB")"
    fi
fi

echo "==> 内置工具链 -> $RES_BIN"
copy_tool "$LIBUSB_SOURCE" "$RES_BIN/libusb_shared.dylib"
copy_tool "$ADB_SOURCE" "$RES_BIN/adb"
copy_tool "$HDC_SOURCE" "$RES_BIN/hdc"

# hdc 通过 @rpath 引用 libusb_shared.dylib，改为与自身同目录的相对路径
if otool -L "$RES_BIN/hdc" | grep -q "libusb_shared.dylib"; then
    install_name_tool -change @rpath/libusb_shared.dylib \
        @executable_path/libusb_shared.dylib "$RES_BIN/hdc" 2>/dev/null \
        || echo "==> 警告：libusb 依赖路径改写失败，hdc 可能无法启动"
fi
install_name_tool -id "@executable_path/libusb_shared.dylib" "$RES_BIN/libusb_shared.dylib" 2>/dev/null || true

# 内置二进制架构检查（与当前机器不匹配时给出提示）
for tool in "$RES_BIN"/*; do
    if [[ -f "$tool" && -x "$tool" ]]; then
        archs="$(lipo -archs "$tool" 2>/dev/null || echo unknown)"
        echo "    $(basename "$tool") 架构: $archs"
    fi
done

# 内置二进制需要独立 ad-hoc 签名（macOS 拒绝未签名或签名失效的包内二进制）
if command -v codesign >/dev/null 2>&1; then
    for tool in "$RES_BIN"/*; do
        if [[ -f "$tool" ]]; then
            codesign --force --sign - --timestamp=none "$tool" >/dev/null 2>&1 \
                || echo "==> 警告：$(basename "$tool") 单独签名失败"
        fi
    done
fi

echo "==> ad-hoc 签名"
if command -v codesign >/dev/null 2>&1; then
    codesign --force --sign - --timestamp=none "$APP_BUNDLE" >/dev/null 2>&1 \
        && echo "==> 签名完成（ad-hoc）" \
        || echo "==> 警告：ad-hoc 签名失败，应用仍可通过 open 启动"
else
    echo "==> 跳过签名（未找到 codesign）"
fi

touch "$APP_BUNDLE"

echo ""
echo "构建成功"
echo "应用包路径: $APP_BUNDLE"
echo "内置工具: $(ls "$CONTENTS_DIR/Resources/bin" 2>/dev/null | tr '\n' ' ')"
echo "启动方式: open \"$APP_BUNDLE\""
