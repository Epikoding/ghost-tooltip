# ghost-tooltip

맥 화면에 남아 사라지지 않는 툴팁(유령 툴팁)을 찾아 없앤다. 낱말은 [GLOSSARY.md](GLOSSARY.md)를 따른다.

## 하는 일

10초마다 화면을 검사한다. 같은 툴팁 창이 같은 자리에 두 번 연속 있고, 두 번 모두 포인터가 50pt 넘게 떨어져 있으면 유령 툴팁으로 본다.

1. **조용한 제거**를 먼저 한다. 소유 앱에만 "자판에 없는 키(0xFF)를 눌렀다 뗐다"는 신호를 보낸다. 포인터도, 앞에 있는 앱도 바뀌지 않는다. 사라지면 기록만 남기고 알리지 않는다.
2. 사라지지 않으면 **알림을 한 번** 보낸다. 알림을 누르면 소유 앱만 껐다 켠다(재시작 제거). 같은 유령에는 다시 알리지 않는다.

소유 앱의 종류에 따라 2번이 달라진다.

| 소유 앱 | 조용한 제거가 실패했을 때 |
|---|---|
| 사용자 앱(KakaoTalk 등) | 알림 한 번. 누르면 그 앱만 껐다 켠다. |
| 시스템 앱(Finder · Dock 등, 꺼도 맥이 되살리는 것) | 알림 없이 다시 켠다. 그것도 실패하면 알림 한 번. |
| 터미널 앱(Ghostty · Terminal 등) | 신호도 보내지 않는다. 알림 한 번, 누르는 동작 없음. |

표준 툴팁 창(층 103)만 이렇게 다룬다. 앱이 직접 그린 말풍선처럼 모양만 비슷한 작은 창은 기록만 하고 건드리지 않는다. 손으로 치는 `scan` · `fix`로는 보이고 지울 수 있다.

## 필요한 것

- macOS. macOS 26.5.1(Apple 실리콘)에서만 확인했다. 다른 버전에서는 툴팁 창의 층이 다를 수 있다.
- Swift 컴파일러(`/usr/bin/swiftc`). Xcode 명령줄 도구에 들어 있다. 없으면 `xcode-select --install`로 설치한다.
- `terminal-notifier`는 없어도 된다. 없으면 알림을 눌러도 아무 일도 일어나지 않는다.
- `~/.local/bin`이 터미널의 PATH에 있어야 `ghost-tooltip` 명령을 이름만으로 부를 수 있다. 없으면 `~/Library/Application Support/ghost-tooltip/bin/ghost-tooltip`을 직접 부른다.

## 설치

```bash
git clone https://github.com/Epikoding/ghost-tooltip.git
cd ghost-tooltip
brew install terminal-notifier          # 누를 수 있는 알림. 없으면 누르는 동작 없이 알림만 나간다
bash scripts/ghost-tooltip.sh install   # 빌드 → 설치 자리에 복사 → 10초 감시 등록 → ghost-tooltip 명령 연결
```

- 설치 자리: `~/Library/Application Support/ghost-tooltip/` (`bin/ghost-tooltip`, `state/`)
- 감시: launchd `com.dj.ghost-tooltip-watch`, 10초마다 `ghost-tooltip watch`
- 명령: `~/.local/bin/ghost-tooltip`

**권한을 한 번 켜야 한다.** 감시 프로그램이 처음 돌 때 맥이 권한 요청 창을 띄운다. 시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용에서 `ghost-tooltip`을 켠다. 켜기 전에는 조용한 제거를 건너뛰고 알림으로만 알린다. 다시 빌드해 설치하면 바이너리가 달라져 권한이 풀리므로, 설치한 뒤 `ghost-tooltip status`로 확인한다.

**알림도 한 번 허용해야 한다.** `terminal-notifier`가 처음 알림을 보낼 때 맥이 허용할지 묻는다. 허용하지 않았으면 시스템 설정 > 알림 > terminal-notifier에서 켠다. 꺼져 있으면 누르는 동작이 없는 기본 알림으로 나가고, 문구에 손으로 칠 명령이 적힌다. `ghost-tooltip notify-test`로 확인한다.

## 쓰는 법

```bash
ghost-tooltip status                    # 감시 등록 · 권한 · 최근 기록
ghost-tooltip notify-test               # 시험 알림을 보낸다(누르면 누른 기록만 남는다)
ghost-tooltip notify-test --check       # 시험 알림을 눌렀는지 확인한다
ghost-tooltip scan                      # 툴팁처럼 떠 있는 창 나열
ghost-tooltip fix --target-pid=<pid>    # 조용한 제거, 안 되면 물어본 뒤 앱을 껐다 켠다
ghost-tooltip fix --quiet-only          # 조용한 제거만
```

`fix`에 대상을 주지 않으면 떠 있는 것 전부가 대상이다. 터미널 앱은 거부한다.

## 지우기

```bash
bash scripts/ghost-tooltip.sh uninstall
```

감시를 멈추고 감시 등록 파일과 `ghost-tooltip` 명령 링크를 지운다. 프로그램과 기록이 든 `~/Library/Application Support/ghost-tooltip/`은 남기므로 필요 없으면 직접 지운다. 시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용의 `ghost-tooltip`도 목록에서 뺀다.

## 기록

`~/Library/Application Support/ghost-tooltip/state/watch.log`에 한 줄씩 남는다. 1MB를 넘으면 `watch.log.1`로 넘긴다.

| 낱말 | 뜻 |
|---|---|
| `TRACKED` | 포인터가 먼데 떠 있는 툴팁 창을 처음 봤다 |
| `REMOVED-QUIET` | 조용한 제거로 사라졌다 |
| `REMOVED-QUIET(manual)` / `REMOVED-RESTART(manual)` | 손으로 친 `fix`가 지웠다 |
| `QUIET-FAILED` | 신호를 보냈지만 남아 있다 |
| `QUIET-SKIPPED(no-access)` | 권한이 없어 신호를 보내지 못했다. 권한이 돌아오면 다음 검사에서 바로 해 본다 |
| `NOTIFIED` | 알림을 보냈다 |
| `REMOVED-RESTART` / `RESTART-FAILED` | 소유 앱을 다시 켜서 사라졌다 / 그래도 남았다 |
| `OBSERVED` | 모양만 비슷한 작은 창이 유령처럼 떠 있었다(건드리지 않음) |
| `ACCESS ok` / `ACCESS missing` | 감시 프로그램의 권한 상태가 바뀌었다 |
| `NOTIFIER-OFF` | 누를 수 있는 알림이 꺼져 있어 기본 알림으로 보냈다 |

줄마다 소유 앱 · 층 · 위치와 크기가 붙는다. 실제 앱의 유령 툴팁에 조용한 제거가 통하는지는 이 기록으로 확인한다.

## 개발

```bash
bash scripts/ghost-tooltip.sh test      # 진짜 유령 툴팁을 만들어 전 과정을 시험한다
```

시험은 `scripts/ghost-lab.swift`로 진짜 유령 툴팁(NSToolTipPanel)을 띄운다. 그러려고 포인터를 세 번, 몇 초씩 저절로 움직인다. 터미널에 손쉬운 사용 권한이 있어야 한다.

| 파일 | 역할 |
|---|---|
| `scripts/ghost-tooltip.swift` | 엔진: scan · fix · watch · status · test |
| `scripts/ghost-lab.swift` | 진짜 유령 툴팁을 만드는 시험용 앱 |
| `scripts/ghost-simulator.swift` | 모양만 비슷한 가짜 창을 띄우는 시험 재료 |
| `scripts/ghost-tooltip.sh` | 빌드 · 설치 입구 |
| `launchd/com.dj.ghost-tooltip-watch.plist.template` | 감시 등록 틀 |

## 알아 둘 것

- 유령 툴팁이 생기는 길 가운데 확인된 것은 하나다. 툴팁이 떠 있을 때 그 창이 닫히면 남는다. 다른 길은 모른다.
- 조용한 제거는 시험용 앱의 유령 툴팁과 KakaoTalk의 살아 있는 툴팁에서 확인했다(2026-12-04, macOS 26.5.1). 실제 앱의 유령 툴팁에서는 아직 확인하지 못했다.
- 메뉴 막대 아이콘의 툴팁은 시험하지 못했다.
- 신호를 받은 앱이 경고음을 낼 수 있다.
- 알림 문구의 앱 이름은 맥이 알려 주는 이름이다. 한글 이름이면 "카카오톡을 껐다 켭니다", 그 밖의 이름이면 "KakaoTalk 앱을 껐다 켭니다"로 나간다.
- 껐다 켤 때 다시 여는 것은 `.app`뿐이다. 앱이 아닌 실행 파일은 끄기만 한다.
- 집중 모드처럼 맥이 배너를 누르고 있을 때는 알림이 화면에 뜨지 않고 알림 센터로만 간다.
