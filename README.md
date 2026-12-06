# ghost-tooltip

한국어 | [English](README.en.md)

맥 화면에 남아서 사라지지 않는 툴팁(유령 툴팁)을 찾아 제거합니다. 용어는 [GLOSSARY.md](GLOSSARY.md)를 따릅니다.

## 하는 일

10초마다 화면을 검사합니다. 같은 툴팁 창이 같은 위치에 두 번 연속 있고, 두 번 모두 포인터가 50pt 넘게 떨어져 있으면 유령 툴팁으로 판정합니다.

1. 먼저 조용한 제거를 시도합니다. 소유 앱에만 키보드에 없는 키(0xFF)를 눌렀다 뗐다는 키 입력 이벤트를 보냅니다. 그래서 포인터 위치나 앞에 있는 앱은 바뀌지 않습니다. 툴팁이 사라지면 기록만 남기고 알림은 보내지 않습니다.
2. 사라지지 않으면 알림을 한 번 보냅니다. 알림을 누르면 소유 앱만 껐다 켭니다(재시작 제거). 같은 유령 툴팁에는 다시 알리지 않습니다.

위 2번의 동작은 소유 앱의 종류에 따라 달라집니다.

| 소유 앱 | 조용한 제거가 실패했을 때 |
|---|---|
| 사용자 앱(KakaoTalk 등) | 알림을 한 번 보냅니다. 알림을 누르면 그 앱만 껐다 켭니다. |
| 시스템 앱(Finder · Dock 등, 꺼도 맥이 다시 실행하는 앱) | 알림 없이 껐다 켭니다. 그래도 남아 있으면 알림을 한 번 보냅니다. |
| 터미널 앱(Ghostty · Terminal 등) | 이벤트를 보내지 않고 알림만 한 번 보냅니다. 알림을 눌러도 앱을 껐다 켜지 않습니다. |

이 처리는 표준 툴팁 창(창 레이어 103)에만 적용합니다. 앱이 직접 그린 말풍선처럼 모양만 비슷한 작은 창은 기록만 하고 제거하지 않습니다. 이런 창도 터미널에서 직접 실행하는 `scan` · `fix`로는 확인하고 제거할 수 있습니다.

## 필요한 것

- macOS 26.5.1(Apple 실리콘)에서만 확인했습니다. 다른 버전에서는 툴팁 창의 레이어 값이 다를 수 있습니다.
- Swift 컴파일러(`/usr/bin/swiftc`)가 필요합니다. Xcode 명령줄 도구에 포함되어 있고, 없으면 `xcode-select --install`로 설치합니다.
- `terminal-notifier`는 선택 사항입니다. 없으면 기본 알림으로 보내는데, 이 알림은 눌러도 앱을 껐다 켜지 않습니다. 대신 알림 문구에 터미널에서 실행할 명령이 적혀 있습니다.
- `ghost-tooltip` 명령을 이름만으로 실행하려면 `~/.local/bin`이 터미널의 PATH에 있어야 합니다. 없으면 `~/Library/Application Support/ghost-tooltip/bin/ghost-tooltip`을 전체 경로로 실행합니다.

## 설치

```bash
git clone https://github.com/Epikoding/ghost-tooltip.git
cd ghost-tooltip
brew install terminal-notifier          # 선택 사항: 누르면 앱을 껐다 켜는 알림
bash scripts/ghost-tooltip.sh install   # 빌드 → 설치 위치에 복사 → 10초 감시 등록 → ghost-tooltip 명령 연결
```

- 설치 위치: `~/Library/Application Support/ghost-tooltip/` (`bin/ghost-tooltip`, `state/`)
- 감시: launchd `com.dj.ghost-tooltip-watch`가 10초마다 `ghost-tooltip watch`를 실행합니다.
- 명령: `~/.local/bin/ghost-tooltip`

**손쉬운 사용 권한을 한 번 켜야 합니다.** 감시 프로그램이 처음 실행될 때 맥이 권한 요청 창을 띄웁니다. 시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용에서 `ghost-tooltip`을 켭니다. 권한을 켜기 전에는 조용한 제거를 건너뛰고 알림만 보냅니다. 다시 빌드해서 설치하면 바이너리가 바뀌어 권한이 해제되므로, 설치한 뒤에는 `ghost-tooltip status`로 권한을 확인합니다.

**알림도 한 번 허용해야 합니다.** `terminal-notifier`가 처음 알림을 보낼 때 맥이 허용 여부를 묻습니다. 허용하지 않았다면 시스템 설정 > 알림 > terminal-notifier에서 켭니다. 꺼져 있으면 눌러도 앱을 껐다 켜지 않는 기본 알림으로 보내고, 알림 문구에 터미널에서 실행할 명령을 적습니다. 알림 설정은 `ghost-tooltip notify-test`로 확인합니다.

## 사용법

```bash
ghost-tooltip status                    # 감시 등록 상태 · 권한 · 최근 기록
ghost-tooltip notify-test               # 시험 알림 보내기(누르면 누른 기록만 남음)
ghost-tooltip notify-test --check       # 시험 알림을 눌렀는지 확인
ghost-tooltip scan                      # 툴팁처럼 떠 있는 창 목록
ghost-tooltip fix --target-pid=<pid>    # 조용한 제거, 실패하면 확인을 받은 뒤 앱을 껐다 켬
ghost-tooltip fix --quiet-only          # 조용한 제거만
```

`fix`에 대상을 지정하지 않으면 떠 있는 툴팁 창 전부가 대상이 됩니다. 터미널 앱의 창은 처리하지 않습니다.

## 설치 제거

```bash
bash scripts/ghost-tooltip.sh uninstall
```

감시를 중지하고 감시 등록 파일(plist)과 `ghost-tooltip` 명령 링크를 삭제합니다. 프로그램과 기록이 들어 있는 `~/Library/Application Support/ghost-tooltip/` 폴더는 남겨 두므로, 필요 없으면 직접 삭제합니다. 시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용 목록의 `ghost-tooltip`도 제거합니다.

## 기록

기록은 `~/Library/Application Support/ghost-tooltip/state/watch.log`에 한 줄씩 남습니다. 파일이 1MB를 넘으면 이름을 `watch.log.1`로 바꿔 보관합니다.

| 항목 | 뜻 |
|---|---|
| `TRACKED` | 포인터와 멀리 떨어진 곳에 떠 있는 툴팁 창을 처음 발견했습니다 |
| `REMOVED-QUIET` | 조용한 제거로 사라졌습니다 |
| `REMOVED-QUIET(manual)` / `REMOVED-RESTART(manual)` | 터미널에서 직접 실행한 `fix`가 제거했습니다 |
| `QUIET-FAILED` | 이벤트를 보냈지만 남아 있습니다 |
| `QUIET-SKIPPED(no-access)` | 권한이 없어 이벤트를 보내지 못했습니다. 권한이 돌아오면 다음 검사에서 바로 다시 시도합니다 |
| `NOTIFIED` | 알림을 보냈습니다 |
| `REMOVED-RESTART` / `RESTART-FAILED` | 소유 앱을 껐다 켜서 사라졌습니다 / 껐다 켜도 남아 있습니다 |
| `OBSERVED` | 모양만 비슷한 작은 창이 유령 툴팁처럼 떠 있었습니다(제거하지 않음) |
| `ACCESS ok` / `ACCESS missing` | 감시 프로그램의 권한 상태가 바뀌었습니다 |
| `NOTIFIER-OFF` | 누르면 앱을 껐다 켜는 알림이 꺼져 있어서 기본 알림으로 보냈습니다 |

각 줄에는 소유 앱 · 레이어 · 위치와 크기가 함께 기록됩니다. 실제 앱의 유령 툴팁에 조용한 제거가 통하는지는 이 기록으로 확인합니다.

## 개발

```bash
bash scripts/ghost-tooltip.sh test      # 실제 유령 툴팁을 만들어 전체 과정을 테스트
```

테스트는 `scripts/ghost-lab.swift`로 실제 유령 툴팁(NSToolTipPanel)을 띄웁니다. 그래서 테스트 중에 포인터가 세 번, 몇 초씩 저절로 움직입니다. 테스트를 실행하는 터미널 앱에 손쉬운 사용 권한이 있어야 합니다.

| 파일 | 역할 |
|---|---|
| `scripts/ghost-tooltip.swift` | 본체: scan · fix · watch · status · test |
| `scripts/ghost-lab.swift` | 실제 유령 툴팁을 만드는 테스트용 앱 |
| `scripts/ghost-simulator.swift` | 모양만 비슷한 가짜 창을 띄우는 테스트용 앱 |
| `scripts/ghost-tooltip.sh` | 빌드 · 설치 스크립트 |
| `launchd/com.dj.ghost-tooltip-watch.plist.template` | 감시 등록 템플릿 |

## 알려진 한계

- 유령 툴팁이 생기는 원인 중 확인된 것은 하나입니다. 툴팁이 떠 있는 상태에서 그 창이 닫히면 툴팁이 남습니다. 다른 원인은 아직 확인하지 못했습니다.
- 조용한 제거는 테스트용 앱의 유령 툴팁과 KakaoTalk에 정상적으로 떠 있는 툴팁에서 확인했습니다(2026-12-04, macOS 26.5.1). 실제 앱의 유령 툴팁에서는 아직 확인하지 못했습니다.
- 메뉴 막대 아이콘의 툴팁은 테스트하지 못했습니다.
- 이벤트를 받은 앱이 경고음을 낼 수 있습니다.
- 알림 문구에는 맥이 제공하는 앱 이름을 그대로 사용합니다. 한글 이름이면 "카카오톡을 껐다 켭니다", 그 밖의 이름이면 "KakaoTalk 앱을 껐다 켭니다"로 표시됩니다.
- 껐다 켤 때 다시 실행하는 것은 `.app`뿐이고, 앱이 아닌 실행 파일은 종료만 합니다.
- 집중 모드처럼 맥이 배너 표시를 막고 있을 때는 알림이 화면에 뜨지 않고 알림 센터에만 쌓입니다.
