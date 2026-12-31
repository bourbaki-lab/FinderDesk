#!/bin/bash
set -euo pipefail

REPO="${FINDERDESK_REPO:-bourbaki-lab/FinderDesk}"
VERSION="${FINDERDESK_VERSION:-v0.4.1}"
BRANCH="${FINDERDESK_BRANCH:-}"
EXPECTED_SHA256="${FINDERDESK_SHA256:-}"
INSTALL_DIR="${FINDERDESK_INSTALL_DIR:-$HOME/Applications}"
BIN_DIR="${FINDERDESK_BIN_DIR:-$HOME/.local/bin}"
APP_PATH="$INSTALL_DIR/FinderDesk.app"
CLI_LINK="$BIN_DIR/finderdesk"

if [[ "${1:-}" == "--uninstall" || "${1:-}" == "uninstall" ]]; then
    echo "FinderDesk 제거 중..."
    pkill -x FinderDesk 2>/dev/null || true
    if [[ -L "$APP_PATH" ]]; then
        echo "오류: $APP_PATH 가 심볼릭 링크이므로 안전상 삭제를 중단합니다." >&2
        exit 1
    fi
    if [[ -e "$APP_PATH" ]]; then
        bundle_id="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP_PATH/Contents/Info.plist" 2>/dev/null || true)"
        if [[ "$bundle_id" != "local.finderdesk.mac" ]]; then
            echo "오류: FinderDesk 번들이 아니므로 삭제를 중단합니다. ($APP_PATH)" >&2
            exit 1
        fi
        if [[ -x "$APP_PATH/Contents/Helpers/finderdesk" ]]; then
            "$APP_PATH/Contents/Helpers/finderdesk" default-viewer off >/dev/null 2>&1 || true
        fi
        rm -rf "$APP_PATH"
    fi
    if [[ -L "$CLI_LINK" ]]; then
        link_target="$(readlink "$CLI_LINK" 2>/dev/null || true)"
        if [[ "$link_target" == *"FinderDesk.app/Contents/Helpers/finderdesk" ]]; then
            rm -f "$CLI_LINK"
        else
            echo "참고: $CLI_LINK 이 FinderDesk CLI를 가리키지 않아 유지합니다." >&2
        fi
    fi
    echo "완료: FinderDesk 앱과 CLI 링크를 제거하고 기본 파일 뷰어를 복원했습니다."
    exit 0
fi

if [[ "$(uname -s)" != "Darwin" ]]; then
    echo "오류: FinderDesk는 macOS 전용 앱입니다." >&2
    exit 1
fi

if ! command -v xcrun >/dev/null 2>&1 || ! xcrun --find swiftc >/dev/null 2>&1; then
    echo "오류: Xcode Command Line Tools가 필요합니다. 아래 명령어로 먼저 설치하세요:" >&2
    echo "  xcode-select --install" >&2
    exit 1
fi

stage="$(mktemp -d "${TMPDIR:-/tmp}/finderdesk-install.XXXXXX")"
trap 'rm -rf "$stage"' EXIT

if [[ -n "$BRANCH" ]]; then
    archive_url="https://github.com/$REPO/archive/refs/heads/$BRANCH.tar.gz"
    ref_label="$REPO@$BRANCH"
else
    archive_url="https://github.com/$REPO/archive/refs/tags/$VERSION.tar.gz"
    ref_label="$REPO@$VERSION"
fi

echo "1/3. FinderDesk 소스 다운로드 중 ($ref_label)..."
archive_file="$stage/source.tar.gz"
curl -fsSL "$archive_url" -o "$archive_file"
if [[ -n "$EXPECTED_SHA256" ]]; then
    actual_sha256="$(shasum -a 256 "$archive_file" | awk '{print $1}')"
    if [[ "$actual_sha256" != "$EXPECTED_SHA256" ]]; then
        echo "오류: 소스 아카이브 SHA-256 검증 실패 (기대값: $EXPECTED_SHA256, 실제값: $actual_sha256)" >&2
        exit 1
    fi
fi
tar -xzf "$archive_file" -C "$stage"
src_dir="$(find "$stage" -mindepth 1 -maxdepth 1 -type d | head -n 1)"

echo "2/3. 로컬 네이티브 빌드 및 설치 중 ($APP_PATH)..."
pkill -x FinderDesk 2>/dev/null || true
mkdir -p "$INSTALL_DIR" "$BIN_DIR"
bash "$src_dir/build.sh" "$INSTALL_DIR"

ln -sf "$APP_PATH/Contents/Helpers/finderdesk" "$CLI_LINK"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_PATH" >/dev/null 2>&1 || true

echo "3/3. 설치 완료!"
"$CLI_LINK" --version || true
echo "  앱 위치: $APP_PATH"
echo "  CLI 링크: $CLI_LINK"
if [[ ":$PATH:" != *":$BIN_DIR:"* ]]; then
    echo "  참고: 터미널에서 바로 'finderdesk'를 쓰려면 PATH에 추가하세요:"
    echo "    export PATH=\"$BIN_DIR:\$PATH\""
fi
echo ""
echo "기본 파일 뷰어로 지정하려면:"
echo "  $CLI_LINK default-viewer on"

if [[ "${FINDERDESK_NO_LAUNCH:-0}" != "1" ]]; then
    open -n "$APP_PATH"
fi
