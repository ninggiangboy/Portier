# Architecture

The app is two targets in one Swift package:

- **`PortierCore`**: finds ports and decides what they are. It does not import SwiftUI or AppKit, and its rules are covered by tests.
- **`Portier`**: the menu bar window, notifications and confirmations.

## Parts

| File or folder | Responsibility |
|---|---|
| `PortierCore/PortScanner` | Combines every source into one list. Remembers what a single scan cannot see: parents that have exited, and when each port last had a client |
| `PortierCore/SocketScanner` | Open ports and connections, from `lsof` |
| `PortierCore/ProcessInspector` | Reads processes from the system: parents, start time, folder, memory, arguments |
| `PortierCore/ProcessIdentity` | Recognises agents, terminals and installed apps. Support for another agent or terminal starts here |
| `PortierCore/OriginResolver` | Who opened a process |
| `PortierCore/SessionStates` | Whether that session is still open |
| `PortierCore/SuspicionRule` | Whether a port counts as forgotten |
| `PortierCore/ProjectResolver`, `CommandName` | The project folder and a readable name for a command |
| `PortierCore/DockerClient` | Published container ports, and stopping a container |
| `PortierCore/ProcessStopper` | Which processes make up a command, and stopping them |
| `PortierCore/StateStore` | The saved settings |
| `Portier/AppModel` | Runs the scans and carries out what the user chooses |
| `Resources/AppIcon.icon` | Icon Composer icon, compiled by `actool` during packaging |
| `site` | The landing page: plain HTML, CSS and JavaScript with no build step. `cf deploy site` publishes it to Cloudflare at portier.ninggiangboy.com, with the settings in `cloudflare.config.ts`. Pushing does not |
| `scripts` | `build-app.sh` builds and signs the app, `make-dmg.sh` packs it into a disk image, `draw-dmg-background.swift` draws the picture behind the icons in its window |

## Where the facts come from

| Fact | Source |
|---|---|
| Ports and connections | `lsof` every 10 seconds. Ports whose session has ended are also checked every 2 seconds |
| Who opened a port | The live parent processes, then the parents seen earlier, then markers in the environment |
| Claude Code sessions | `~/.claude/sessions/*.json`, checked against the running process |
| Paseo agents | `paseo ls --all --global --json`. An agent that is `closed` or archived has ended |
| opencode sessions | Whether any opencode process other than its shared background server is running |
| Containers | `docker ps`, grouped by Docker Compose labels |

## Rules

1. **Unknown never means ended.** When a source cannot be read, the session counts as unknown and the port is not marked. The format of `~/.claude/sessions` is private to Claude Code and may change.
2. **A process is its PID and its start time.** macOS reuses PIDs, so `ProcessStopper` checks both right before every signal.
3. **A parent of PID 1 does not mean orphaned.** Ordinary apps have it too.
4. **`OPENCODE` beats Claude Code and Paseo markers.** Every opencode session runs in one shared server, which passes on the markers of whoever first started it.
5. **Never keep other environment values.** `AgentMarkers` lists the only ones that survive parsing.
6. **Stop a container through Docker, never the process that holds its port.** That process is the container engine itself.
7. **Do not use `netstat` or the TCP table in the kernel.** macOS 27 hides their rows from other apps, without reporting an error.

## Release

1. Raise `CFBundleShortVersionString` and `CFBundleVersion` in `scripts/build-app.sh`, commit, and tag it `v<version>`.
2. Run `scripts/build-app.sh --dmg <folder>`. Finder lays out the window, so this needs a logged-in Mac.
3. Attach the disk image to a GitHub release, with its SHA-256 in the notes.
