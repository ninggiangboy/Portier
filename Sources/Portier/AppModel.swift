import AppKit
import Observation
import PortierCore

struct ProjectGroup: Identifiable {
    let id: String
    let name: String
    let entries: [PortEntry]
}

@Observable
final class AppModel {
    private(set) var entries: [PortEntry] = []
    private(set) var hasLoaded = false
    private(set) var scanFailed = false
    private(set) var stopping: Set<String> = []
    private(set) var state: SavedState
    /// The outcome of the last action, shown at the bottom of the popover.
    private(set) var message: String?

    private let store = StateStore()
    private let scanner: PortScanner
    private let notifier: Notifier
    private var isScanning = false

    init() {
        let saved = store.load()
        state = saved
        notifier = Notifier(announced: saved.notified)
        scanner = PortScanner(
            origins: Dictionary(saved.origins.map { ($0.process, $0.origin) }, uniquingKeysWith: { first, _ in first }))
        notifier.onStop = { [weak self] id in self?.stopFromNotification(id) }
        notifier.onIgnore = { [weak self] id in self?.ignore(id) }
        Task { await notifier.requestPermission() }
        Task {
            while !Task.isCancelled {
                await refresh()
                for _ in 0..<5 {
                    try? await Task.sleep(for: .seconds(2), tolerance: .milliseconds(200))
                    await scanner.sampleConnections()
                }
            }
        }
    }

    // MARK: Sections

    var suspected: [PortEntry] { entries.filter(\.isSuspected) }
    var systemEntries: [PortEntry] { entries.filter { $0.category == .system } }

    var projects: [ProjectGroup] {
        let visible = entries.filter { $0.category == .user && !$0.isSuspected }
        return Dictionary(grouping: visible, by: Self.groupID)
            .map { id, entries in
                ProjectGroup(id: id, name: entries.first?.projectName ?? "No Project", entries: entries)
            }
            .sorted {
                // Ports without a project come last.
                if $0.id.isEmpty != $1.id.isEmpty { return $1.id.isEmpty }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
    }

    private static func groupID(_ entry: PortEntry) -> String { entry.projectPath ?? entry.projectName ?? "" }

    // MARK: Scanning

    func refresh() async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }
        let options = ScanOptions(
            idleThreshold: TimeInterval(state.idleMinutes * 60), keptKeys: Set(state.kept.map(\.key)),
            dismissed: state.dismissed)
        guard let result = await scanner.scan(options) else {
            scanFailed = true
            return
        }
        scanFailed = false
        hasLoaded = true
        entries = result.entries
        // The user may have changed these while the scan was running.
        applyUserChoices()

        let running = Set(entries.compactMap(\.processKey))
        let ids = Set(entries.map(\.id))
        var next = state
        next.origins = result.origins
            .map { SavedState.SavedOrigin(process: $0.key, origin: $0.value) }
            .sorted { ($0.process.pid, $0.process.startMicros) < ($1.process.pid, $1.process.startMicros) }
        next.dismissed.formIntersection(running)
        next.notified.formIntersection(ids)
        for entry in suspected where next.notified.insert(entry.id).inserted {
            notifier.announce(entry)
        }
        update(next)
        notifier.withdraw(except: Set(suspected.map(\.id)))
    }

    private func applyUserChoices() {
        let keys = Set(state.kept.map(\.key))
        for index in entries.indices {
            entries[index].isKept = keys.contains(entries[index].keepKey)
            let isDismissed = entries[index].processKey.map(state.dismissed.contains) ?? false
            if entries[index].isKept || isDismissed { entries[index].isSuspected = false }
        }
        notifier.withdraw(except: Set(suspected.map(\.id)))
    }

    private func update(_ next: SavedState) {
        guard next != state else { return }
        state = next
        do { try store.save(next) } catch {
            message = "Could not save settings: \(error.localizedDescription)"
        }
    }

    // MARK: Quick actions

    func open(_ entry: PortEntry) {
        guard let url = entry.url else { return }
        NSWorkspace.shared.open(url)
    }

    func copyURL(_ entry: PortEntry) {
        guard let url = entry.url else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        message = "Copied \(url.absoluteString)"
    }

    func setKept(_ entry: PortEntry, _ isKept: Bool) {
        var next = state
        next.kept.removeAll { $0.key == entry.keepKey }
        if isKept {
            next.kept.append(KeptItem(key: entry.keepKey, name: entry.name, project: entry.projectName))
        }
        update(next)
        applyUserChoices()
    }

    func removeKept(_ item: KeptItem) {
        var next = state
        next.kept.removeAll { $0.key == item.key }
        update(next)
        applyUserChoices()
    }

    func setIdleMinutes(_ minutes: Int) {
        var next = state
        next.idleMinutes = minutes
        update(next)
    }

    private func ignore(_ id: String) {
        guard let key = entries.first(where: { $0.id == id })?.processKey else { return }
        var next = state
        next.dismissed.insert(key)
        update(next)
        applyUserChoices()
    }

    // MARK: Stopping

    func stop(_ entry: PortEntry) {
        Task { await stop([entry], title: "Stop \(entry.name)?", alwaysConfirm: false) }
    }

    func stopProject(_ group: ProjectGroup) {
        // Suspected ports are shown in their own section but still belong to the project.
        let members = entries.filter { $0.category == .user && Self.groupID($0) == group.id }
        let targets = members.filter { !$0.isKept && !$0.isAgentProcess }
        let skipped = members.filter { $0.isKept || $0.isAgentProcess }
        guard !targets.isEmpty else {
            message = "Everything in \(group.name) is being kept."
            return
        }
        Task { await stop(targets, title: "Stop everything in \(group.name)?", skipped: skipped, alwaysConfirm: true) }
    }

    private func stopFromNotification(_ id: String) {
        Task {
            // The notification may be hours old, so decide on what is running now.
            await refreshWhenIdle()
            guard let entry = entries.first(where: { $0.id == id }) else { return }
            await stop([entry], title: "Stop \(entry.name)?", alwaysConfirm: false)
        }
    }

    private func stop(
        _ requested: [PortEntry], title: String, skipped: [PortEntry] = [], alwaysConfirm: Bool
    ) async {
        let targets = requested.filter { !stopping.contains($0.id) && $0.category == .user }
        guard !targets.isEmpty else { return }
        let ids = Set(targets.map(\.id))
        stopping.formUnion(ids)
        defer { stopping.subtract(ids) }

        var containers: [String: String] = [:]
        var processes: [ProcessRecord] = []
        for target in targets {
            switch target.owner {
            case .container(let id, let name):
                containers[id] = name
            case .process(let key):
                let known = Set(processes.map(\.key))
                processes += (ProcessStopper.currentPlan(for: key)?.processes ?? []).filter { !known.contains($0.key) }
            }
        }

        // One command or container can hold several ports. Nothing outside the request goes down unannounced.
        let keys = Set(processes.map(\.key))
        let alsoAffected = entries.filter { entry in
            guard !ids.contains(entry.id) else { return false }
            switch entry.owner {
            case .container(let id, _): return containers[id] != nil
            case .process(let key): return keys.contains(key)
            }
        }
        let endsAgent = targets.contains(where: \.isAgentProcess)
        if alwaysConfirm || endsAgent || !alsoAffected.isEmpty {
            var sections = ["Will stop:\n" + Self.list(targets)]
            if endsAgent { sections.append("This is a coding agent. Its open sessions end with it.") }
            if !alsoAffected.isEmpty {
                sections.append("Also stops, because the same command or container runs it:\n" + Self.list(alsoAffected))
            }
            if !skipped.isEmpty { sections.append("Stays open:\n" + Self.list(skipped)) }
            guard Confirmation.ask(title, detail: sections.joined(separator: "\n\n"), action: "Stop") else { return }
        }

        async let stubborn = ProcessStopper.stop(processes)
        var failures = await stopContainers(containers)
        let survivors = await stubborn
        if !survivors.isEmpty {
            let names = Set(survivors.map(\.executableName)).sorted().joined(separator: ", ")
            let isForced = Confirmation.ask(
                "\(names) did not stop",
                detail: "It had 5 seconds. Forcing it to stop can lose unsaved data.",
                action: "Force Stop")
            let isLeft = isForced ? await !ProcessStopper.forceStop(survivors).isEmpty : true
            if isLeft { failures.append(names) }
        }

        await refreshWhenIdle()
        let reopened = targets.filter { target in entries.contains { $0.port == target.port } }
        if !failures.isEmpty {
            message = "Could not stop: \(failures.joined(separator: ", "))"
        } else if !reopened.isEmpty {
            message = "Asked it to stop, but port \(Self.ports(reopened)) is still open."
        } else {
            message = "Stopped port \(Self.ports(targets))"
        }
    }

    private func stopContainers(_ containers: [String: String]) async -> [String] {
        await withTaskGroup(of: String?.self) { group in
            for (id, name) in containers {
                group.addTask { await DockerClient.stop(containerID: id) ? nil : name }
            }
            var failures: [String] = []
            for await failure in group { if let failure { failures.append(failure) } }
            return failures
        }
    }

    /// A scan already under way started before the ports closed, so its result would be out of date.
    private func refreshWhenIdle() async {
        while isScanning { try? await Task.sleep(for: .milliseconds(50)) }
        await refresh()
    }

    private static func list(_ entries: [PortEntry]) -> String {
        entries.map { "• \($0.port)  \($0.name)" }.joined(separator: "\n")
    }

    private static func ports(_ entries: [PortEntry]) -> String {
        Set(entries.map(\.port)).sorted().map(String.init).joined(separator: ", ")
    }
}

extension PortEntry {
    var processKey: ProcessKey? {
        if case .process(let key) = owner { return key }
        return nil
    }
}
