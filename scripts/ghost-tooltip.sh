#!/bin/bash
# ghost-tooltip 개발용 입구 — 소스가 바뀌었으면 빌드하고 엔진에 넘긴다. 설치도 여기서 한다.
#   scan | fix | watch | test   저장소에서 빌드한 엔진으로 돌린다
#   status                      설치된 감시의 상태를 본다
#   install | uninstall         설치 자리에 넣고 10초 감시를 건다 / 걷어 낸다
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$REPO/bin"; SRC="$REPO/scripts"
LABEL="com.dj.ghost-tooltip-watch"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
DEST="$HOME/Library/Application Support/ghost-tooltip"
LINK="$HOME/.local/bin/ghost-tooltip"

build() { # $1 = 이름. 소스가 바이너리보다 새로울 때만 컴파일한다
    local src="$SRC/$1.swift" out="$BIN/$1"
    if [[ ! -x "$out" || "$src" -nt "$out" ]]; then
        echo "[build] $1 컴파일 중..." >&2
        mkdir -p "$BIN"
        /usr/bin/swiftc -O -o "$out" "$src" 1>&2
    fi
}

case "${1:-help}" in
    scan|fix|watch|notify-test)
        build ghost-tooltip
        GT_SKILL_DIR="$REPO" exec "$BIN/ghost-tooltip" "$@"
        ;;
    test)
        build ghost-tooltip
        build ghost-lab
        build ghost-simulator
        GT_SKILL_DIR="$REPO" exec "$BIN/ghost-tooltip" "$@"
        ;;
    status)
        if [[ -x "$DEST/bin/ghost-tooltip" ]]; then exec "$DEST/bin/ghost-tooltip" status; fi
        echo "설치되지 않음 — $0 install"
        ;;
    install)
        build ghost-tooltip
        mkdir -p "$DEST/bin" "$DEST/state" "$HOME/Library/LaunchAgents" "$(dirname "$LINK")"
        # 도는 중인 감시를 먼저 내린 뒤 바이너리를 바꾼다
        launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
        cp "$BIN/ghost-tooltip" "$DEST/bin/ghost-tooltip.new"
        mv -f "$DEST/bin/ghost-tooltip.new" "$DEST/bin/ghost-tooltip"
        sed "s|__INSTALL_DIR__|$DEST|g" "$REPO/launchd/$LABEL.plist.template" > "$PLIST"
        ln -sf "$DEST/bin/ghost-tooltip" "$LINK"
        launchctl bootstrap "gui/$(id -u)" "$PLIST"
        echo "설치됨: $DEST/bin/ghost-tooltip (10초마다 검사)"
        echo "명령: $LINK"
        echo "권한: 바이너리가 바뀌면 손쉬운 사용 권한이 풀린다 — ghost-tooltip status 로 확인한다"
        ;;
    uninstall)
        launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
        rm -f "$PLIST" "$LINK"
        echo "걷어 냄: 감시 중지, plist 와 명령 링크 제거 ($DEST 의 바이너리와 기록은 남긴다)"
        ;;
    help|*)
        cat <<'USAGE'
ghost-tooltip.sh — 유령 툴팁을 찾아 없앤다 (개발용 입구)
  scan [--json]      툴팁처럼 떠 있는 창을 나열한다
  fix [...]          조용한 제거를 먼저 하고, 안 되면 앱을 껐다 켠다
  watch              검사 한 번
  test               진짜 유령 툴팁을 만들어 전 과정을 시험한다(포인터가 잠깐 움직인다)
  status             설치된 감시의 등록 · 권한 · 최근 기록
  notify-test [--check]  시험 알림을 보낸다 / 눌렀는지 확인한다(앱은 건드리지 않는다)
  install            설치 자리에 넣고 10초 감시를 건다
  uninstall          감시를 걷어 낸다
USAGE
        [[ "${1:-help}" == "help" ]] || exit 2
        ;;
esac
