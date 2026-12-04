---
name: ghost-tooltip
description: 맥 화면에 툴팁(도움말 태그)·파일명 상자가 고아로 남아 안 사라질 때 소유 프로세스를 특정해 제거한다. 트리거 - "유령 툴팁", "고스트 툴팁", "툴팁이 안 사라져", "툴팁 잔상", "tooltip stuck", "화면에 검은 상자가 계속 떠 있어", 재부팅해야 사라진다는 호소. scan으로 소유자·티어를 판정하고, 시스템 프로세스는 자동 재시작·사용자 앱은 확인 후 재시작·호스트(Orca/터미널)는 보호하며, 소멸 검증까지 보고한다.
---

# ghost-tooltip — 유령 툴팁 진단·해결

유령 툴팁 = 앱이 mouse-exit 이벤트를 놓쳐 닫지 못한 툴팁 창. 소유 앱을 재시작하면 반드시 사라진다(재부팅 불필요). 원리·실증 기록: `memory/mac_ghost_tooltip_fix.md`, 상세 스펙: 이 폴더 구조 참조.

## 엔진 경로

```
ENGINE=~/.claude/skills/ghost-tooltip/scripts/ghost-tooltip.sh
```

## Claude 처리 절차

1. **진단**: `$ENGINE scan --json` 실행. `candidates`가 비면 "유령 툴팁 후보 없음"으로 보고하고 종료.
2. **티어별 조치** (후보마다):
   - `allowlist` (Finder·Dock·screencaptureui 등 자동 재기동 무해) → 즉시 `$ENGINE fix --yes --target-window <window>` 실행.
   - `user` (Chrome·Slack 등 사용자 앱) → **AskUserQuestion으로 확인 후** `$ENGINE fix --yes --target-pid <pid>`. Chrome이면 주소창 `chrome://restart`(세션 완전 보존)를 우선 안내.
   - `host` (Orca·cmux·터미널 등 이 세션의 조상) → 자동 조치 금지. 해당 앱에서 다른 요소에 호버해 새 툴팁을 유도하거나 수동 재시작을 안내.
3. **검증·보고**: fix 출력의 "제거 확인(재스캔에서 창 소멸)"을 확인해 보고. 실패 시(`창이 아직 남아 있음`) 로그아웃→로그인이 최후 수단임을 안내.
4. **감시 제안**: `$ENGINE status`가 "미등록"이면 1분 주기 자동 감시(`$ENGINE install-watch`)를 제안. 감시는 연속 2회 스캔 유지+마우스 원거리일 때만 유령으로 확정하고, allowlist는 자동 제거+알림, 사용자 앱은 알림만 보낸다.

## 폴백 (스크립트/빌드 실패 시)

아래 최소 레시피를 scratchpad에 `.swift`로 저장해 `swift <파일>`로 실행하고, 소유자를 확인해 그 앱만 재시작(SIGTERM)한 뒤 재실행으로 소멸을 확인한다. Chrome 소유면 주소창 `chrome://restart`가 우선.

```swift
import CoreGraphics
import Foundation
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
for w in list {
    let layer = (w["kCGWindowLayer"] as? NSNumber)?.intValue ?? 0
    guard (100...999).contains(layer) else { continue }
    print(layer, w["kCGWindowOwnerPID"] ?? 0, w["kCGWindowOwnerName"] ?? "?", w["kCGWindowBounds"] ?? [:])
}
```

(원리·실증 상세는 이 맥의 auto-memory `mac_ghost_tooltip_fix.md`에 있으나 머신 로컬 파일이라 다른 맥에는 없을 수 있다 — 이 인라인 레시피가 정본.)

## 검증

- E2E: `$ENGINE test` — 가짜 유령창(툴팁 레이어 215×19)으로 탐지→user확인경로→host가드→watch휴리스틱→제거→소멸검증 전 과정, PASS/FAIL 출력.
- 감시 상태: `$ENGINE status`, 로그 `state/watch.log`.

## 주의

- `bin/`(컴파일 산출물)·`state/`(감시 상태·로그)는 git 미추적 — 맥마다 최초 실행 시 자동 빌드된다.
- 권한 불필요(창 목록·마우스 위치는 무권한 API). 알림만 최초 1회 허용 필요할 수 있음.
- 자동 kill 판단 기준은 엔진 상수 `ALLOWLIST`/`HOST_NAMES`(`scripts/ghost-tooltip.swift`)에서 수정.
