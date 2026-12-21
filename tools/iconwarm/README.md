# Icon warmup for macOS

This optional helper uses AppKit to draw icons into temporary bitmaps. It opens no applications, saves no bitmaps and never clears or edits the system icon cache. It helps when the IconServices software fallback shows slow first draws. It cannot repair the underlying texture serialization errors or prevent macOS from evicting icons.

## Installation

Run as the desktop user from the checkout with Command Line Tools installed. New [reinstall kits](../../docs/REINSTALL.md) exclude this optional login job.

```sh
bash tools/iconwarm/install.sh --check
bash tools/iconwarm/install.sh --install
```

The installer refuses to replace an existing helper or job. The low-priority Aqua LaunchAgent runs once immediately and once at each graphical login. There is no timer or KeepAlive. It does not read personal documents, build file previews or reach icons drawn internally by individual apps.

The helper prepares the Dock, Settings sidebar, desktop and app grid first. It also covers nested utilities, General Settings, extension management, common file types and folders. Apps and file types use 16, 24, 32, 48, 64 and 128 pixel requests. Settings uses 20 in place of 24 for the sidebar. Legacy preference panes use 16 and 32. The helper reuses each image within a batch. On a cold login, drawing more sizes can increase CPU use and total work. Repeat runs measure the warm cache.

## Checking after a restart

```sh
tail -1 "$HOME/Library/Logs/RX7700XT-IconWarm.log"
launchctl print "gui/$(id -u)/local.rx7700xt.iconwarm"
```

Look for a new timestamp, `limited=0`, `empty=0` and equal completed and expected counts. The last exit code should be zero and the job should be stopped. Exit 2 means a draw had no visible pixels. Generic icons can still have visible pixels. Exit 3 means an incomplete pass.

If the helper detects a replacement icon index or a switch between Light and Dark appearance while running, it restarts the pass once. It stops scheduling work after a second reset, 1,600 requests or 195 seconds, including retries. A pending system request can finish later. Icons may still fill in while it works. Changing appearance after the helper exits can result in new first-use draws.

## Removal

```sh
launchctl bootout "gui/$(id -u)/local.rx7700xt.iconwarm"
rm "$HOME/Library/LaunchAgents/local.rx7700xt.iconwarm.plist"
rm "$HOME/Library/Application Support/RX7700XT/IconWarm/iconwarm"
```

The aggregate timing log can be kept or removed independently.
