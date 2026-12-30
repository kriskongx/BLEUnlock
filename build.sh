#!/usr/bin/env bash

set -euo pipefail

# ============================================================
# BLEUnlock Local Build Script
# ============================================================

PROJECT="BLEUnlock.xcodeproj"
SCHEME="BLEUnlock"
CONFIGURATION="Release"
BUILD_DIR="build"

APP_NAME="BLEUnlock.app"
APP_PATH="${BUILD_DIR}/Build/Products/${CONFIGURATION}/${APP_NAME}"

DMG_DIR="${BUILD_DIR}/dmg"
DMG_NAME="BLEUnlock.dmg"

INSTALL_DIR="/Applications"

# ============================================================
# Colors
# ============================================================

RED="\033[31m"
GREEN="\033[32m"
YELLOW="\033[33m"
BLUE="\033[34m"
CYAN="\033[36m"
BOLD="\033[1m"
RESET="\033[0m"

info() {
    echo -e "${BLUE}ℹ${RESET} $*"
}

success() {
    echo -e "${GREEN}✓${RESET} $*"
}

warn() {
    echo -e "${YELLOW}⚠${RESET} $*"
}

error() {
    echo -e "${RED}✗${RESET} $*" >&2
}

step() {
    echo
    echo -e "${CYAN}${BOLD}==> $*${RESET}"
}

# ============================================================
# Help
# ============================================================

show_help() {
    cat <<EOF
BLEUnlock 本地编译脚本

用法:
    ./build.sh [选项]

选项:
    -c, --clean       编译前删除 build 目录
    -i, --install     编译完成后关闭旧进程、安装到 /Applications、自动重启并清理 build 目录
    -d, --dmg         编译完成后生成 BLEUnlock.dmg
    -t, --test        运行单元测试（接近度判定 + 命名/快捷键/信号校准）
    -a, --all         清理 + 编译 + 安装 + 生成 DMG
    --setup-cert      创建本地持久化代码签名证书（避免每次重编后重复授权辅助功能）
    -h, --help        显示帮助

示例:

    # 普通编译
    ./build.sh

    # 清理后重新编译
    ./build.sh --clean

    # 编译并安装
    ./build.sh --install

    # 编译并生成 DMG
    ./build.sh --dmg

    # 全部执行
    ./build.sh --all

输出:

    App:
        ${APP_PATH}

    DMG:
        ${BUILD_DIR}/${DMG_NAME}

EOF
}

# ============================================================
# Arguments
# ============================================================

CLEAN=false
INSTALL=false
CREATE_DMG=false
RUN_TESTS=false
SETUP_CERT=false
LOCAL_CERT_NAME="BLEUnlock Local Dev"

while [[ $# -gt 0 ]]; do
    case "$1" in
        -c|--clean)
            CLEAN=true
            ;;
        -i|--install)
            INSTALL=true
            ;;
        -d|--dmg)
            CREATE_DMG=true
            ;;
        -t|--test)
            RUN_TESTS=true
            ;;
        -a|--all)
            CLEAN=true
            INSTALL=true
            CREATE_DMG=true
            ;;
        --setup-cert)
            SETUP_CERT=true
            ;;
        -h|--help)
            show_help
            exit 0
            ;;
        *)
            error "未知参数: $1"
            echo
            show_help
            exit 1
            ;;
    esac

    shift
done

run_tests() {
    step "运行单元测试"

    TEST_TMPDIR="$(mktemp -d)"
    trap 'rm -rf "${TEST_TMPDIR:-}"' EXIT
    local cache_dir="${TEST_TMPDIR}/module-cache"
    mkdir -p "${cache_dir}"

    local arch
    arch="$(uname -m)"
    local macos_target="${arch}-apple-macosx12.0"

    info "1/3 接近度与防误锁逻辑测试…"
    swiftc -target "${macos_target}" -module-cache-path "${cache_dir}" \
        BLEUnlock/ProximityEvidence.swift \
        Tests/main.swift \
        -o "${TEST_TMPDIR}/test_proximity"
    "${TEST_TMPDIR}/test_proximity"

    info "2/3 设备命名、快捷键、更新器与信号校准测试…"
    swiftc -target "${macos_target}" -module-cache-path "${cache_dir}" \
        -import-objc-header BLEUnlock/BLEUnlock-Bridging-Header.h \
        BLEUnlock/ProximityEvidence.swift \
        BLEUnlock/appleDeviceNames.swift \
        BLEUnlock/LEDeviceInfo.swift \
        BLEUnlock/BLEAdvertisementParser.swift \
        BLEUnlock/BLEDevice.swift \
        BLEUnlock/BLE.swift \
        BLEUnlock/FeatureModels.swift \
        BLEUnlock/ProximityTuning.swift \
        BLEUnlock/ReturnBrief.swift \
        BLEUnlock/ReturnBriefService.swift \
        BLEUnlock/WeeklyReport.swift \
        BLEUnlock/SystemHardwareDetectors.swift \
        BLEUnlock/WebDAVClient.swift \
        BLEUnlock/EventNotificationClient.swift \
        BLEUnlock/BackupCrypto.swift \
        BLEUnlock/HotKeyManager.swift \
        BLEUnlock/AppUpdateInstaller.swift \
        Tests/features_test.swift \
        Tests/tuning_test.swift \
        Tests/return_brief_test.swift \
        -framework Cocoa \
        -framework Carbon \
        -framework CoreAudio \
        -framework CoreMediaIO \
        -framework CoreBluetooth \
        -framework IOBluetooth \
        -o "${TEST_TMPDIR}/test_features"
    "${TEST_TMPDIR}/test_features"

    info "3/3 本地化语法与双语一致性检查…"
    plutil -lint BLEUnlock/Base.lproj/Localizable.strings BLEUnlock/zh-Hans.lproj/Localizable.strings >/dev/null
    python3 - <<'PY'
import glob, re, sys

def parse_strings(path):
    with open(path, encoding='utf-8') as f:
        return set(re.findall(r'^"([^"]+)"\s*=', f.read(), re.M))

base = parse_strings('BLEUnlock/Base.lproj/Localizable.strings')
zh = parse_strings('BLEUnlock/zh-Hans.lproj/Localizable.strings')
only_base = sorted(base - zh)
only_zh = sorted(zh - base)
if only_base or only_zh:
    print(f"Localization mismatch! Only in Base: {only_base}, Only in zh-Hans: {only_zh}", file=sys.stderr)
    sys.exit(1)
code = "\n".join(open(p, encoding='utf-8').read() for p in glob.glob('BLEUnlock/*.swift'))
used_keys = set(re.findall(r'(?:\bt|NSLocalizedString)\(\s*"([^"]+)"', code))
missing_in_strings = sorted(k for k in used_keys if k not in base)
if missing_in_strings:
    print(f"Missing localization keys referenced in code: {missing_in_strings}", file=sys.stderr)
    sys.exit(1)
literals = set(re.findall(r'"([a-z0-9_]+)"', code))
unreferenced = sorted(k for k in base if k not in literals)
if unreferenced:
    print(f"Unreferenced localization keys: {unreferenced}", file=sys.stderr)
    sys.exit(1)
print(f"Passed localization audit ({len(base)} keys in Base & zh-Hans, 0 missing, 0 undefined, 0 unreferenced)")
PY

    success "全部单元测试通过"
    exit 0
}

if [[ "${RUN_TESTS}" == true ]]; then
    run_tests
fi

# ============================================================
# Setup persistent local code-signing certificate (optional)
# ============================================================

setup_local_cert() {
    step "创建本地代码签名证书: ${LOCAL_CERT_NAME}"

    if security find-identity -p codesigning 2>/dev/null | grep -Fq "\"${LOCAL_CERT_NAME}\""; then
        success "本地证书已存在: ${LOCAL_CERT_NAME}"
        info "后续执行 ./build.sh -i 将自动使用该证书签名，无需重复授权辅助功能"
        exit 0
    fi

    local openssl_bin="/usr/bin/openssl"
    if [[ ! -x "${openssl_bin}" ]]; then
        if ! command -v openssl >/dev/null 2>&1; then
            error "未找到 openssl，无法自动生成证书"
            exit 1
        fi
        openssl_bin="$(command -v openssl)"
    fi

    CERT_TMPDIR="$(mktemp -d)"
    trap 'rm -rf "${CERT_TMPDIR:-}"' EXIT

    cat > "${CERT_TMPDIR}/cert.conf" <<EOF
[req]
distinguished_name = req_dn
x509_extensions = v3_codesign
prompt = no

[req_dn]
CN = ${LOCAL_CERT_NAME}

[v3_codesign]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
EOF

    "${openssl_bin}" req -x509 -newkey rsa:2048 -nodes \
        -keyout "${CERT_TMPDIR}/key.pem" \
        -out "${CERT_TMPDIR}/cert.pem" \
        -days 3650 \
        -config "${CERT_TMPDIR}/cert.conf" >/dev/null 2>&1

    # macOS security import requires legacy PKCS#12 algorithms (built-in /usr/bin/openssl
    # LibreSSL produces them natively; OpenSSL 3+ needs -legacy).
    if "${openssl_bin}" version 2>/dev/null | grep -qi "^OpenSSL [3-9]"; then
        "${openssl_bin}" pkcs12 -export -legacy \
            -inkey "${CERT_TMPDIR}/key.pem" \
            -in "${CERT_TMPDIR}/cert.pem" \
            -out "${CERT_TMPDIR}/cert.p12" \
            -passout pass:bleunlock >/dev/null 2>&1
    else
        "${openssl_bin}" pkcs12 -export \
            -inkey "${CERT_TMPDIR}/key.pem" \
            -in "${CERT_TMPDIR}/cert.pem" \
            -out "${CERT_TMPDIR}/cert.p12" \
            -passout pass:bleunlock >/dev/null 2>&1
    fi

    local keychain
    keychain="$(security default-keychain -d user | tr -d '[:space:]"')"
    if [[ -z "${keychain}" ]]; then
        keychain="${HOME}/Library/Keychains/login.keychain-db"
    fi

    security import "${CERT_TMPDIR}/cert.p12" \
        -k "${keychain}" \
        -P "bleunlock" \
        -T /usr/bin/codesign \
        -T /usr/bin/security >/dev/null

    info "正在将证书设为代码签名受信任（可能会弹出一次钥匙串授权提示）…"
    security add-trusted-cert -p codeSign -k "${keychain}" "${CERT_TMPDIR}/cert.pem"

    success "本地代码签名证书创建并信任完成: ${LOCAL_CERT_NAME}"
    info "现在可以运行 ./build.sh -i 重新签名安装；授予一次辅助功能权限后，后续重编将永久保留权限"
    exit 0
}

if [[ "${SETUP_CERT}" == true ]]; then
    setup_local_cert
fi

# ============================================================
# Check environment
# ============================================================

step "检查编译环境"

if ! command -v xcodebuild >/dev/null 2>&1; then
    error "未找到 xcodebuild"
    exit 1
fi

if ! command -v codesign >/dev/null 2>&1; then
    error "未找到 codesign"
    exit 1
fi

if [[ ! -d "${PROJECT}" ]]; then
    error "未找到项目: ${PROJECT}"
    error "请在 BLEUnlock 项目根目录运行此脚本"
    exit 1
fi

info "Xcode:"
xcodebuild -version

success "环境检查通过"

# ============================================================
# Clean
# ============================================================

if [[ "${CLEAN}" == true ]]; then
    step "清理旧的编译文件"

    rm -rf "${BUILD_DIR}"

    success "已删除 ${BUILD_DIR}"
fi

# ============================================================
# Version
# ============================================================
#
# 注意：BLEUnlock.xcodeproj 里的 MARKETING_VERSION / CURRENT_PROJECT_VERSION
# 是仓库中硬编码的值（长期停留在 1.13.6 / 1），并不会随 git tag 自动更新。
# GitHub Release 是由 .github/workflows/release.yml 在 xcodebuild 命令行上传
# MARKETING_VERSION / CURRENT_PROJECT_VERSION 覆盖的，所以官方 DMG 显示的是 tag
# 版本号。本地直接 xcodebuild 不传这两个参数，就会显示 pbxproj 里的旧版本。
# 这里按 CI 同样的方式从 git tag 推导，保证本地打包版本号一致。

step "计算版本号"

BASE_TAG="$(git describe --tags --match 'v[0-9]*' --match '[0-9]*' --abbrev=0 2>/dev/null || true)"
CSS_VERSION="${BASE_TAG#v}"
if [[ -z "${CSS_VERSION}" ]]; then
    CSS_VERSION="0.0.0"
fi

AHEAD_COUNT=0
if [[ -n "${BASE_TAG}" ]]; then
    AHEAD_COUNT="$(git rev-list --count "${BASE_TAG}..HEAD" 2>/dev/null || echo 0)"
fi

# 可用环境变量覆盖：VERSION=1.14.5 BUILD_NUMBER=42 ./build.sh
MARKETING_VERSION="${VERSION:-${CSS_VERSION}}"
CURRENT_PROJECT_VERSION="${BUILD_NUMBER:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"

info "最近的 tag: ${BASE_TAG:-<无>}${AHEAD_COUNT:+ (HEAD 之后还有 ${AHEAD_COUNT} 个提交)}"
info "MARKETING_VERSION=${MARKETING_VERSION}"
info "CURRENT_PROJECT_VERSION=${CURRENT_PROJECT_VERSION}"

# ============================================================
# Build
# ============================================================

step "编译 BLEUnlock"

# 过滤 Xcode 后台探测锁屏 iOS 真机时在 stderr 刷屏的无关 DTDeviceKit 堆栈，
# 同时原样保留所有编译器错误/警告及 xcodebuild 退出码。
filter_xcodebuild_stderr() {
    awk '
        /DTDKRemoteDeviceConnection:.*(com\.apple\.mobile\.notification_proxy|com\.apple\.dtdevicekit|passcode protected)/ {
            in_dtdk = 1
            next
        }
        in_dtdk {
            if (/^[[:space:]]+[0-9]+[[:space:]]+/ || /^\), DVTRadarComponentKey=/) {
                next
            }
            in_dtdk = 0
        }
        { print; fflush() }
    ' >&2
}

xcodebuild \
    -project "${PROJECT}" \
    -scheme "${SCHEME}" \
    -configuration "${CONFIGURATION}" \
    -destination "generic/platform=macOS" \
    -derivedDataPath "${BUILD_DIR}" \
    MARKETING_VERSION="${MARKETING_VERSION}" \
    CURRENT_PROJECT_VERSION="${CURRENT_PROJECT_VERSION}" \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    build \
    2> >(filter_xcodebuild_stderr)

if [[ ! -d "${APP_PATH}" ]]; then
    error "编译完成，但没有找到:"
    error "${APP_PATH}"
    exit 1
fi

success "编译成功"
info "App: ${APP_PATH}"
info "Bundle: $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${APP_PATH}/Contents/Info.plist" 2>/dev/null) ($(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "${APP_PATH}/Contents/Info.plist" 2>/dev/null))"

# ============================================================
# Sign
# ============================================================

RESOLVED_SIGN_IDENTITY="${SIGN_IDENTITY:-}"
if [[ -z "${RESOLVED_SIGN_IDENTITY}" ]]; then
    # 优先使用 Apple 官方根链证书（Developer ID / Apple Development），
    # 可同时跨重编永久保留辅助功能权限与登录钥匙串 ACL；未配置时回退本地自签名证书。
    RESOLVED_SIGN_IDENTITY="$(
        security find-identity -v -p codesigning 2>/dev/null \
            | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' \
            | head -n 1 || true
    )"
    if [[ -z "${RESOLVED_SIGN_IDENTITY}" ]]; then
        RESOLVED_SIGN_IDENTITY="$(
            security find-identity -v -p codesigning 2>/dev/null \
                | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' \
                | head -n 1 || true
        )"
    fi
    if [[ -z "${RESOLVED_SIGN_IDENTITY}" ]] \
        && security find-identity -v -p codesigning 2>/dev/null | grep -Fq "\"${LOCAL_CERT_NAME}\""; then
        RESOLVED_SIGN_IDENTITY="${LOCAL_CERT_NAME}"
    fi
fi

if [[ -n "${RESOLVED_SIGN_IDENTITY}" ]]; then
    step "执行持久化证书签名 (${RESOLVED_SIGN_IDENTITY})"
    codesign \
        --force \
        --deep \
        --sign "${RESOLVED_SIGN_IDENTITY}" \
        --timestamp=none \
        "${APP_PATH}"
    success "签名完成（权限将在后续重编中保持有效）"
else
    step "执行 Ad-hoc 签名"
    codesign \
        --force \
        --deep \
        --sign - \
        --timestamp=none \
        "${APP_PATH}"
    success "签名完成"
    warn "当前使用 Ad-hoc 签名，每次重编都会变更签名哈希，导致 macOS 要求重新勾选辅助功能权限"
    info "建议运行一次 ./build.sh --setup-cert 创建本地签名证书，即可在后续重编中永久保留权限"
fi

# ============================================================
# Verify
# ============================================================

step "验证签名"

codesign \
    --verify \
    --deep \
    --strict \
    --verbose=2 \
    "${APP_PATH}"

success "签名验证通过"

# ============================================================
# Install
# ============================================================

if [[ "${INSTALL}" == true ]]; then
    step "安装到 ${INSTALL_DIR}"

    TARGET="${INSTALL_DIR}/${APP_NAME}"

    if pgrep -x "BLEUnlock" >/dev/null 2>&1; then
        info "检测到正在运行的 BLEUnlock，正在关闭…"
        osascript -e 'tell application "BLEUnlock" to quit' >/dev/null 2>&1 || true
        pkill -TERM -x "BLEUnlock" >/dev/null 2>&1 || true

        for _ in $(seq 1 15); do
            if ! pgrep -x "BLEUnlock" >/dev/null 2>&1; then
                break
            fi
            sleep 0.2
        done

        if pgrep -x "BLEUnlock" >/dev/null 2>&1; then
            warn "应用未在预期时间内退出，强制结束进程…"
            pkill -KILL -x "BLEUnlock" >/dev/null 2>&1 || true
            sleep 0.3
        fi
        success "已关闭旧进程"
    fi

    if [[ -d "${TARGET}" ]]; then
        warn "发现已有版本:"
        warn "${TARGET}"
    fi

    if [[ -w "${INSTALL_DIR}" ]] && { [[ ! -e "${TARGET}" ]] || [[ -O "${TARGET}" ]]; }; then
        rm -rf "${TARGET}"
        cp -R "${APP_PATH}" "${INSTALL_DIR}/"
    else
        sudo rm -rf "${TARGET}"
        sudo cp -R "${APP_PATH}" "${INSTALL_DIR}/"
        sudo chown -R "$(id -un):admin" "${TARGET}"
    fi

    success "安装完成"
    info "${TARGET}"

    info "正在启动 BLEUnlock…"
    open "${TARGET}"
    success "已重新启动 BLEUnlock"
fi

# ============================================================
# DMG
# ============================================================

if [[ "${CREATE_DMG}" == true ]]; then
    step "生成 DMG"

    rm -rf "${DMG_DIR}"
    mkdir -p "${DMG_DIR}"

    cp -R "${APP_PATH}" "${DMG_DIR}/"

    ln -s /Applications "${DMG_DIR}/Applications"

    rm -f "${BUILD_DIR}/${DMG_NAME}"

    hdiutil create \
        -volname "BLEUnlock" \
        -srcfolder "${DMG_DIR}" \
        -ov \
        -format UDZO \
        "${BUILD_DIR}/${DMG_NAME}"

    rm -rf "${DMG_DIR}"

    success "DMG 生成完成"
    info "${BUILD_DIR}/${DMG_NAME}"
fi

# ============================================================
# Cleanup build directory after install
# ============================================================

CLEANED_BUILD=false
if [[ "${INSTALL}" == true && -d "${BUILD_DIR}" ]]; then
    step "清理构建目录"
    if [[ "${CREATE_DMG}" == true ]]; then
        find "${BUILD_DIR}" -mindepth 1 -maxdepth 1 ! -name "${DMG_NAME}" -exec rm -rf {} +
        success "已清理构建缓存（保留 ${BUILD_DIR}/${DMG_NAME}）"
    else
        rm -rf "${BUILD_DIR}"
        success "已清理构建目录: ${BUILD_DIR}"
    fi
    CLEANED_BUILD=true
fi

# ============================================================
# Result
# ============================================================

echo
echo -e "${GREEN}${BOLD}========================================${RESET}"
echo -e "${GREEN}${BOLD} BLEUnlock 构建完成${RESET}"
echo -e "${GREEN}${BOLD}========================================${RESET}"

if [[ "${CLEANED_BUILD}" == false ]]; then
    echo
    echo -e "App:"
    echo -e "  ${CYAN}${APP_PATH}${RESET}"
fi

if [[ "${CREATE_DMG}" == true ]]; then
    echo
    echo -e "DMG:"
    echo -e "  ${CYAN}${BUILD_DIR}/${DMG_NAME}${RESET}"
fi

if [[ "${INSTALL}" == true ]]; then
    echo
    echo -e "Installed:"
    echo -e "  ${CYAN}${INSTALL_DIR}/${APP_NAME}${RESET}"
fi

echo
