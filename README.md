# Portier

A macOS menu bar app that shows which project and which coding agent opened each port, and helps you stop the servers they left running.

[See what it does](https://portier.ninggiangboy.com/), or [download the latest version](https://github.com/ninggiangboy/Portier/releases/latest).

<img src="docs/images/popover.png" width="380" alt="The Portier window: two ports marked Probably Forgotten, and the other ports grouped by project">

## Features

- **Every open TCP port, grouped by project**, based on the folder the server runs in or its Docker Compose project.
- **Who opened it**: you from a terminal, Claude Code, Paseo or opencode. This still works after the opener has exited.
- **Probably Forgotten**: ports whose session has ended and that nobody uses. The menu bar shows how many there are, and you get one notification for each.
- **Open** in the browser, **Copy URL** or **Stop**, for one port or a whole project.
- **Always Keep** for the servers you want left alone.

## Install

Requires macOS 27 or later on Apple silicon.

1. Download the `.dmg` from the [latest release](https://github.com/ninggiangboy/Portier/releases/latest) and open it.
2. Drag **Portier** onto the **Applications** folder.
3. Open Portier from Applications. The app is not notarized by Apple, so macOS blocks it the first time: close the message, go to **System Settings → Privacy & Security**, and choose **Open Anyway** next to Portier. This is needed only once per download.

<img src="docs/images/install.png" width="500" alt="The disk image window, with Portier on the left and the Applications folder on the right">

If you prefer the terminal, this does the same as step 3:

```sh
xattr -dr com.apple.quarantine /Applications/Portier.app
```

Portier appears in the menu bar, not in the Dock. If you cannot see its door icon, the menu bar is full: choose **«** to show the hidden icons.

To start it with your Mac, add it in **System Settings → General → Login Items**.

### Update

The app does not update itself. Quit Portier, install the new `.dmg` the same way, and choose **Replace** when asked. Your settings stay.

### Uninstall

Quit Portier and move it from Applications to the Trash. To also remove its settings:

```sh
rm -rf ~/Library/"Application Support"/Portier
```

## When a port counts as forgotten

All of these must be true:

1. Portier knows who opened it.
2. That agent session or terminal window has closed.
3. Nobody has connected to it for 30 minutes. You can change this in Settings. Time your Mac spends asleep does not count.
4. You have not chosen **Always Keep** for it, or **Ignore** on its notification.

When Portier cannot tell, it treats the port as still wanted. Containers and ports held by installed apps are never marked. Portier never stops anything by itself.

## Limits

- A connection shorter than about two seconds can be missed, so a server that is rarely used may be marked although you still want it.
- A browser tab left open keeps its server in use.
- Only processes that belong to you are shown.
- opencode runs all its sessions through one background server. Portier can mark that server when no session is using it. Stopping it ends any opencode session that still depends on it.

## Build

Requires Xcode with Swift 6.4 or later.

```sh
swift test                              # quick tests
PORTIER_LIVE=1 swift test               # also compares with lsof on this Mac
scripts/build-app.sh --run              # build and open
scripts/build-app.sh --install          # build and copy to /Applications
scripts/build-app.sh --dmg <folder>     # build and pack a disk image for a release
```

See [docs/architecture.md](docs/architecture.md) for how the code is organised and where to make a change.

## Privacy

Portier sends nothing over the internet. It reads the environment of the processes you run to find the markers agents leave there, such as a session ID, and drops everything else, including tokens.

`~/Library/Application Support/Portier/state.json` holds your settings, the servers you keep, and who opened the servers that are running. Command lines are stored only as a hash, because they can contain passwords.

## Disclaimer

This is a personal project, not affiliated with Anthropic, Paseo, opencode or Docker.
