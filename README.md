# FinderDesk

> 어지럽게 열려 있는 macOS Finder 창들을 한 창에서 통합 관리하는 초경량 네이티브 Swift 앱  
> A lightweight native macOS Swift app that unifies open Finder windows, retained folder sessions, and grouped favorite trees in one fast workspace.

![FinderDesk 전체 화면](docs/screenshots/01-overview.png)

- **외부 의존성 0개** · 순수 Apple Swift/AppKit 네이티브 (약 600KB)
- **POSIX 고속 디렉터리 스캔** · 1,500개 파일 기준 ~8.5ms
- **완전 무료 오픈소스 (MIT License)**

---

## 빠른 설치 (터미널 1줄 · Gatekeeper 경고 없음)

사용자 Mac에서 5초 만에 직접 로컬 빌드해 `~/Applications/FinderDesk.app`에 설치하고 `finderdesk` CLI를 연결합니다. (macOS 13 이상, Xcode Command Line Tools 필요)

```bash
curl -fsSL https://raw.githubusercontent.com/bourbaki-lab/FinderDesk/v0.4.1/install.sh | bash
```

제거하려면:

```bash
curl -fsSL https://raw.githubusercontent.com/bourbaki-lab/FinderDesk/v0.4.1/install.sh | bash -s -- --uninstall
```

> 릴리스 ZIP을 직접 받을 경우 [Releases](https://github.com/bourbaki-lab/FinderDesk/releases)에 함께 제공되는 `SHA256SUMS.txt`로 무결성을 검증할 수 있습니다 (`shasum -a 256 -c SHA256SUMS.txt`).

---

## 화면별 주요 기능 및 사용법

### 1. 열린 Finder 창 통합 · 닫혀도 자동 보관 · 즐겨찾기 그룹 트리

<img src="docs/screenshots/02-sidebar-sessions-and-groups.png" width="230" alt="열린 창 보관 및 즐겨찾기 그룹 트리" />

- **열린 창 통합 & 자동 보관**:
  - 현재 열려 있는 실제 Finder 창은 초록 아이콘(`Finder · 열림`)으로 표시되고, **시스템 Finder 창을 닫아도 목록에서 사라지지 않고 `보관됨` 상태로 유지**됩니다. 앱을 껐다 켜도 그대로 복원되며, 같은 폴더를 Finder에서 다시 열면 중복 없이 자동 재결합됩니다.
  - 상단에 고정하고 싶은 창은 우클릭 → **상단 고정 / 해제**로 핀 고정할 수 있습니다.
  - 목록에서 지우고 싶은 항목은 **`⌫(Delete)`** 또는 우클릭 → **목록에서 제거**로 직접 삭제하거나, **닫힌 항목 일괄 정리**로 한 번에 비울 수 있습니다.
- **즐겨찾기 그룹화 & 폴더 트리**:
  - `즐겨찾기` 오른쪽 **`+` 버튼 → 새 그룹 만들기…**로 북마크 폴더처럼 원하는 그룹(`프로젝트`, `디자인` 등, 중첩 하위 그룹 포함)을 만듭니다.
  - `열린 창`, `파일 목록`, 기존 즐겨찾기 항목을 그룹 위로 **드래그&드롭**하거나 `⌘D` / 우클릭으로 추가·이동할 수 있으며, 각 즐겨찾기 폴더의 실제 하위 폴더도 화살표(`▸`)로 바로 펼쳐 탐색합니다.

### 2. 실시간 검색(`⌘F`) · 다중 컬럼 정렬 · 선택 용량 요약

![실시간 검색 및 크기순 정렬](docs/screenshots/03-search-and-sort.png)

- 우측 상단 검색창(`⌘F`)에서 띄어쓰기로 여러 단어를 동시에 필터링할 수 있으며, 한글 NFC/NFD 정규화를 자동 처리합니다.
- `이름` · `수정일` · `크기` 헤더를 클릭해 오름차순/내림차순으로 즉시 정렬합니다(폴더 상단 유지, 정렬 설정 자동 저장).
- 하단 상태바에 검색 일치 개수, 전체 폴더·파일 개수 및 총 용량, 다중 선택 항목 용량이 실시간으로 표시됩니다.

### 3. 숨김 파일 토글(`⇧⌘.`) · 세션별 뒤로/앞으로 히스토리(`⌘[` / `⌘]`)

![숨김 파일 보기 및 뒤로 앞으로 히스토리](docs/screenshots/04-hidden-and-history.png)

- `⇧⌘.` 단축키로 `.gitignore` 등 숨김 파일을 즉시 보거나 가릴 수 있습니다.
- 상단 툴바의 `<` `>` 버튼 또는 `⌘[` / `⌘]`로 세션별 폴더 이동 이력을 브라우저처럼 오갈 수 있습니다.

### 4. 기본 파일 뷰어(`NSFileViewer`) + Finder 열릴 때 최상단 자동 전면 호출

- 상단 메뉴 **FinderDesk → 기본 파일 뷰어로 설정 (`NSFileViewer`)** 또는 터미널에서 `finderdesk default-viewer on`을 실행하면, 다른 앱에서 Finder로 파일·폴더를 열 때 FinderDesk가 직접 열립니다.
- 시스템 Finder가 직접 열리거나 활성화돼도 실시간 감지해 해당 폴더를 선택하고 FinderDesk를 가장 위로 올려줍니다. (FinderDesk 안에서 직접 **Finder에서 보기**를 누른 경우 3.5초간 자동 억제로 시스템 Finder 사용을 방해하지 않습니다.)
- 툴바 **핀 아이콘** 또는 **`⌥⌘T`**로 **항상 위에 표시**를 켜고 끌 수 있습니다.

---

## 단축키

| 단축키 | 동작 |
|---|---|
| `⌘F` | 현재 폴더 실시간 검색 |
| `⌘D` | 현재 폴더를 즐겨찾기에 추가 |
| `⌘[` / `⌘]` | 현재 창 폴더 뒤로 / 앞으로 이동 |
| `⌥⌘←` | 직전에 보던 열린 창으로 전환 |
| `⌘↑` | 상위 폴더 열기 |
| `⌘1` ~ `⌘9` | 왼쪽 열린 창 1~9번 빠른 전환 |
| `Space` | 선택한 파일 Quick Look 미리보기 |
| `⇧⌘.` | 숨김 파일 보기 / 가리기 |
| `⌘C` / `⌥⌘C` | 선택한 경로 복사 / 파일명 복사 |
| `⌘⌫` | 선택한 파일 휴지통으로 이동 |
| `⌫` (열린 창 목록) | 선택한 항목을 목록에서 제거 |
| `⌥⌘T` | 항상 위에 표시 토글 |
| `⌘O` | 새 폴더 열기 |
| `⇧⌘W` | 선택한 열린 항목 닫기 |
| 열린 창 두 번 클릭 | 해당 위치를 시스템 Finder에서 보기 |

처음 실제 Finder 창을 연결할 때 **Finder 연결**을 누르고 macOS 자동화 권한을 허용해 주세요.

---

## CLI 사용법

공백·한글·특수문자가 포함된 경로도 그대로 전달합니다. 터미널이나 AI 에이전트 스크립트에서 결과물 폴더·파일을 바로 띄울 때 유용합니다.

```bash
finderdesk open "/경로/작업 폴더"
finderdesk reveal "/경로/작업 폴더/결과물.pdf"
finderdesk previous
finderdesk default-viewer on      # macOS 기본 파일 뷰어로 지정
finderdesk default-viewer off     # 시스템 Finder로 복원
finderdesk default-viewer status  # 현재 설정 확인
finderdesk --version
```

---

## 직접 빌드 및 테스트

```bash
git clone https://github.com/bourbaki-lab/FinderDesk.git
cd FinderDesk
./build.sh                        # 현재 아키텍처 빌드
FINDERDESK_UNIVERSAL=1 ./build.sh # Universal Binary (arm64 + x86_64)
open build/FinderDesk.app
```

회귀 테스트 실행:

```bash
mkdir -p build
xcrun swiftc -swift-version 5 Sources/Model.swift Sources/Directory.swift Sources/OpenRequest.swift Sources/Favorites.swift Sources/DefaultViewer.swift Tests/main.swift -o build/model-tests
./build/model-tests
```

---

## English Overview

**FinderDesk** is a zero-dependency native macOS (13+) Swift/AppKit workspace designed for people who always end up with a dozen scattered Finder windows.

- **Unified Finder Window Hub**: Mirrors all live Finder windows in one sidebar, **retains closed Finder windows** as browsable sessions until you explicitly delete them, and seamlessly re-binds when reopened.
- **Grouped Favorites Tree**: Organize favorite folders into nested custom groups with drag-and-drop, while still expanding live subfolders inline.
- **Default File Viewer & Auto-Raise**: Optional `NSFileViewer` integration (`finderdesk default-viewer on`) plus automatic front-most raise whenever Finder activates.
- **Fast Native UX**: ~8.5ms POSIX scan for 1,500 files, clickable column sorting, `⌘F` real-time search, `⇧⌘.` hidden files, per-session back/forward history, Quick Look, drag & drop, and CLI (`open`, `reveal`, `previous`, `default-viewer`).

Install in one line (compiles locally on your Mac in ~5 seconds — no Gatekeeper warning):

```bash
curl -fsSL https://raw.githubusercontent.com/bourbaki-lab/FinderDesk/v0.4.1/install.sh | bash
```

MIT License — Bourbaki Lab.
