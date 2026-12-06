#!/bin/bash
set -euo pipefail

REPO="${FINDERDESK_REPO:-bourbaki-lab/FinderDesk}"
BRANCH="${FINDERDESK_BRANCH:-main}"
INSTALL_DIR="${FINDERDESK_INSTALL_DIR:-$HOME/Applications}"
BIN_DIR="${FINDERDESK_BIN_DIR:-$HOME/.local/bin}"
APP_PATH="$INSTALL_DIR/FinderDesk.app"
CLI_LINK="$BIN_DIR/finderdesk"

if [[ "${1:-}" == "--uninstall" || "${1:-}" == "uninstall" ]]; then
    echo "FinderDesk 제거 중..."
    pkill -x FinderDesk 2>/dev/null || true
    if [[ -x "$APP_PATH/Contents/Helpers/finderdesk" ]]; then
        "$APP_PATH/Contents/Helpers/finderdesk" default-viewer off >/dev/null 2>&1 || true
    fi
    rm -f "$CLI_LINK"
    rm -rf "$APP_PATH"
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

echo "1/3. FinderDesk 소스 다운로드 중 ($REPO@$BRANCH)..."
curl -fsSL "https://github.com/$REPO/archive/refs/heads/$BRANCH.tar.gz" | tar -xz -C "$stage"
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
