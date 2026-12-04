#!/bin/bash
# ghost-tooltip 엔트리포인트 — 빌드 캐시 관리 + 엔진 위임 + launchd 설치
set -euo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BIN="$SKILL_DIR/bin"; SRC="$SKILL_DIR/scripts"
PLIST_LABEL="com.dj.ghost-tooltip-watch"
PLIST_DST="$HOME/Library/LaunchAgents/$PLIST_LABEL.plist"
export GT_SKILL_DIR="$SKILL_DIR"

build() { # $1 = 타깃 이름 (소스가 바이너리보다 새로울 때만 컴파일)
    local src="$SRC/$1.swift" out="$BIN/$1"
    if [[ ! -x "$out" || "$src" -nt "$out" ]]; then
        echo "[build] $1 컴파일 중..." >&2
        mkdir -p "$BIN"
        /usr/bin/swiftc -O -o "$out" "$src" 1>&2
    fi
}

case "${1:-help}" in
    scan|fix|watch)
        build ghost-tooltip
        exec "$BIN/ghost-tooltip" "$@"
        ;;
    test)
        build ghost-tooltip
        build ghost-simulator
        exec "$BIN/ghost-tooltip" "$@"
        ;;
    install-watch)
        build ghost-tooltip
        build ghost-simulator
        mkdir -p "$HOME/Library/LaunchAgents" "$SKILL_DIR/state"
        sed "s|__SKILL_DIR__|$SKILL_DIR|g" "$SKILL_DIR/launchd/$PLIST_LABEL.plist.template" > "$PLIST_DST"
        launchctl bootout "gui/$(id -u)" "$PLIST_DST" 2>/dev/null || true
        launchctl bootstrap "gui/$(id -u)" "$PLIST_DST"
        echo "설치됨: 1분 주기 감시 (plist: $PLIST_DST, 로그: $SKILL_DIR/state/watch.log)"
        ;;
    uninstall-watch)
        launchctl bootout "gui/$(id -u)" "$PLIST_DST" 2>/dev/null || true
        rm -f "$PLIST_DST"
        echo "해제됨: 감시 중지 및 plist 제거"
        ;;
    status)
        if launchctl print "gui/$(id -u)/$PLIST_LABEL" >/dev/null 2>&1; then
            echo "감시: 등록됨 (1분 주기, $PLIST_DST)"
        else
            echo "감시: 미등록 (설치: ghost-tooltip.sh install-watch)"
        fi
        echo "--- 최근 로그 ---"
        tail -5 "$SKILL_DIR/state/watch.log" 2>/dev/null || echo "(로그 없음)"
        ;;
    help|*)
        cat <<'EOF'
ghost-tooltip.sh — 유령 툴팁 진단·해결
  scan [--json]      툴팁 레이어 후보 나열 (소유자·티어·권장 명령)
  fix [--yes] ...    티어드 제거 + 소멸 검증
  watch              1회 감시 스캔 (launchd가 1분마다 호출)
  test               시뮬레이터 E2E 테스트
  install-watch      launchd 1분 주기 감시 등록
  uninstall-watch    감시 해제
  status             감시 등록 상태·최근 로그
EOF
        [[ "${1:-help}" == "help" ]] || exit 2
        ;;
esac
