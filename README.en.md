# ghost-tooltip

[한국어](README.md) | English

A macOS tool that finds tooltips stuck on screen after the pointer has left (ghost tooltips) and removes them. It first tries to do this without quitting the app that owns them.

The notifications and command output are in Korean. Log lines use English keywords, listed under [Log](#log).

## Terms

- **Ghost tooltip**: a tooltip that stays on screen above other windows after the pointer has moved away.
- **Owner app**: the app that put the ghost tooltip on screen.
- **Quiet removal**: removing the ghost tooltip without quitting the owner app. You never see that it was there.
- **Restart removal**: quitting and reopening the owner app to remove the ghost tooltip. Unsaved text in that app can be lost.

The Korean definitions are in [GLOSSARY.md](GLOSSARY.md).

## How it works

Every 10 seconds the tool checks the screen. If the same tooltip window sits at the same position on two checks in a row, and the pointer is more than 50pt away both times, the tool treats it as a ghost tooltip.

1. It tries quiet removal first. It sends a key event for a key that no keyboard has (0xFF, pressed and released) to the owner app only. The pointer and the frontmost app stay as they are. If the tooltip disappears, the tool writes a log line and sends no notification.
2. If the tooltip is still there, the tool sends one notification. Clicking it quits and reopens the owner app (restart removal). The tool does not notify again about the same ghost tooltip.

Step 2 depends on the kind of owner app.

| Owner app | When quiet removal fails |
|---|---|
| User app (KakaoTalk, etc.) | Sends one notification. Clicking it quits and reopens that app only. |
| System app (Finder, Dock, etc., which macOS relaunches when they quit) | Quits the app without a notification and lets macOS relaunch it. If the tooltip is still there, sends one notification. |
| Terminal app (Ghostty, Terminal, etc.) | Sends no key event, only one notification. Clicking the notification does not restart the app. |

This applies only to standard tooltip windows (window layer 103). Small windows that only look like tooltips, such as speech bubbles an app draws itself, are logged and left alone. You can still list and remove them with `scan` and `fix` from the terminal.

## Requirements

- Tested only on macOS 26.5.1 (Apple silicon). Other versions may put tooltip windows on a different layer.
- The Swift compiler (`/usr/bin/swiftc`), which comes with the Xcode Command Line Tools. Install them with `xcode-select --install` if needed.
- `terminal-notifier` is optional. Without it the tool sends a plain notification instead. Clicking that one does not restart the app, so its text includes the command to run in the terminal.
- To run `ghost-tooltip` by name, `~/.local/bin` must be on your shell's PATH. Otherwise run `~/Library/Application Support/ghost-tooltip/bin/ghost-tooltip` by its full path.

## Install

```bash
git clone https://github.com/Epikoding/ghost-tooltip.git
cd ghost-tooltip
brew install terminal-notifier          # optional: notifications that restart the app when clicked
bash scripts/ghost-tooltip.sh install   # build → copy to the install folder → register the 10-second check → link the ghost-tooltip command
```

- Install folder: `~/Library/Application Support/ghost-tooltip/` (`bin/ghost-tooltip`, `state/`)
- Background check: launchd job `com.dj.ghost-tooltip-watch` runs `ghost-tooltip watch` every 10 seconds.
- Command: `~/.local/bin/ghost-tooltip`

**Turn on Accessibility access once.** The first time the background check runs, macOS asks for permission. Turn on `ghost-tooltip` in System Settings > Privacy & Security > Accessibility. Until you do, the tool skips quiet removal and only sends notifications. Rebuilding and reinstalling changes the binary, which revokes the permission, so check it with `ghost-tooltip status` after each install.

**Allow notifications once.** The first time `terminal-notifier` sends a notification, macOS asks whether to allow it. If you declined, turn it on in System Settings > Notifications > terminal-notifier. While it is off, the tool falls back to a plain notification that does not restart the app and includes the command to run in the terminal. Check your notification setup with `ghost-tooltip notify-test`.

## Usage

```bash
ghost-tooltip status                    # background check, permission, recent log lines
ghost-tooltip notify-test               # send a test notification (clicking it only records the click)
ghost-tooltip notify-test --check       # check whether the test notification was clicked
ghost-tooltip scan                      # list windows that look like tooltips
ghost-tooltip fix --target-pid=<pid>    # quiet removal; if that fails, ask, then restart the app
ghost-tooltip fix --quiet-only          # quiet removal only
```

Without a target, `fix` acts on every tooltip window on screen. It does not touch windows that belong to terminal apps.

## Uninstall

```bash
bash scripts/ghost-tooltip.sh uninstall
```

This stops the background check and deletes the launchd plist and the `ghost-tooltip` command link. The `~/Library/Application Support/ghost-tooltip/` folder, which holds the program and its log, stays; delete it yourself if you no longer need it. Also remove `ghost-tooltip` from the list in System Settings > Privacy & Security > Accessibility.

## Log

The tool writes one line per event to `~/Library/Application Support/ghost-tooltip/state/watch.log`. When the file passes 1MB it is renamed to `watch.log.1`.

| Keyword | Meaning |
|---|---|
| `TRACKED` | First sighting of a tooltip window far from the pointer |
| `REMOVED-QUIET` | Quiet removal worked |
| `REMOVED-QUIET(manual)` / `REMOVED-RESTART(manual)` | A `fix` run from the terminal removed it |
| `QUIET-FAILED` | The key event was sent but the tooltip is still there |
| `QUIET-SKIPPED(no-access)` | No permission to send the key event. The next check retries as soon as permission is back |
| `NOTIFIED` | A notification was sent |
| `REMOVED-RESTART` / `RESTART-FAILED` | Restarting the owner app removed it / it stayed after the restart |
| `OBSERVED` | A small window that only looks like a tooltip stayed on screen (left alone) |
| `ACCESS ok` / `ACCESS missing` | The background check's permission changed |
| `NOTIFIER-OFF` | Clickable notifications were off, so a plain notification was sent |

Each line also records the owner app, layer, position and size. This log is how you can tell whether quiet removal works on ghost tooltips from real apps.

## Development

```bash
bash scripts/ghost-tooltip.sh test      # create real ghost tooltips and test the whole flow
```

The test uses `scripts/ghost-lab.swift` to create real ghost tooltips (NSToolTipPanel). To do that it moves the pointer on its own three times, for a few seconds each. The terminal app running the test needs Accessibility access.

| File | Role |
|---|---|
| `scripts/ghost-tooltip.swift` | Main program: scan, fix, watch, status, test |
| `scripts/ghost-lab.swift` | Test app that creates real ghost tooltips |
| `scripts/ghost-simulator.swift` | Test app that shows fake windows that only look like tooltips |
| `scripts/ghost-tooltip.sh` | Build and install script |
| `launchd/com.dj.ghost-tooltip-watch.plist.template` | launchd job template |

## Known limitations

- Only one cause of ghost tooltips is confirmed: the window closes while its tooltip is showing. Other causes are not known yet.
- Quiet removal was confirmed on ghost tooltips from the test app and on a normal, visible KakaoTalk tooltip (2026-12-04, macOS 26.5.1). It has not yet been confirmed on a ghost tooltip from a real app.
- Tooltips on menu bar icons have not been tested.
- The app that receives the key event may play an alert sound.
- Notifications use the app name macOS reports. A Korean name reads "카카오톡을 껐다 켭니다" and any other name reads "KakaoTalk 앱을 껐다 켭니다" ("quits and reopens <app>").
- A restart reopens only `.app` bundles. Other executables are only quit.
- When macOS holds back banners, for example in a Focus mode, notifications go straight to Notification Center without appearing on screen.
