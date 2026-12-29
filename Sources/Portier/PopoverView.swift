import PortierCore
import SwiftUI

struct PopoverView: View {
    let model: AppModel
    @State private var expandedPort: String?
    @State private var collapsed: Set<String> = []
    @State private var showsSystem = false
    @State private var showsSettings = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if showsSettings {
                SettingsView(model: model)
            } else {
                ScrollView { content }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxHeight: 560)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let message = model.message {
                Divider()
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
            }
        }
        .frame(width: 380)
        .task { await model.refresh() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("Portier").font(.headline)
            Spacer()
            Button("Rescan", systemImage: "arrow.clockwise") { Task { await model.refresh() } }
            Button(showsSettings ? "Close Settings" : "Settings", systemImage: showsSettings ? "xmark" : "gearshape") {
                showsSettings.toggle()
            }
            Button("Quit Portier", systemImage: "power") { NSApp.terminate(nil) }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            if model.scanFailed {
                note("Could not read the open ports. The list below may be out of date.")
            }
            if !model.suspected.isEmpty { suspectedSection }
            ForEach(model.projects) { group in
                section(
                    group.name, count: group.entries.count,
                    isExpanded: !collapsed.contains(group.id),
                    toggle: { collapsed.formSymmetricDifference([group.id]) }
                ) {
                    ForEach(group.entries) { row($0) }
                    if !group.id.isEmpty {
                        Button("Stop Project", role: .destructive) { model.stopProject(group) }
                            .controlSize(.small)
                            .padding(.top, 4)
                    }
                }
            }
            if model.hasLoaded, model.projects.isEmpty, model.suspected.isEmpty {
                note("No project has a port open.")
            } else if !model.hasLoaded, !model.scanFailed {
                note("Scanning…")
            }
            if !model.systemEntries.isEmpty {
                section(
                    "System & Apps", count: model.systemEntries.count, isExpanded: showsSystem,
                    toggle: { showsSystem.toggle() }
                ) {
                    ForEach(model.systemEntries) { entry in
                        PortLine(entry: entry).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var suspectedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Probably Forgotten", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
                .accessibilityAddTraits(.isHeader)
            ForEach(model.suspected) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    PortLine(entry: entry, trailing: entry.projectName ?? "")
                    PortDetail(entry: entry, model: model)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.orange.opacity(0.12))
    }

    private func row(_ entry: PortEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                expandedPort = expandedPort == entry.id ? nil : entry.id
            } label: {
                PortLine(entry: entry).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows what you can do with it")
            if expandedPort == entry.id {
                PortDetail(entry: entry, model: model).padding(.bottom, 6)
            }
        }
    }

    private func section(
        _ title: String, count: Int, isExpanded: Bool, toggle: @escaping () -> Void,
        @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: toggle) {
                HStack {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(.secondary)
                    Text(title).fontWeight(.semibold).lineLimit(1)
                    Spacer()
                    Text(count == 1 ? "1 port" : "\(count) ports").foregroundStyle(.secondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            if isExpanded { content() }
            Divider().padding(.top, 4)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
    }

    private func note(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).padding(14)
    }
}

struct PortLine: View {
    let entry: PortEntry
    var trailing: String?

    var body: some View {
        HStack(spacing: 8) {
            Text(String(entry.port)).monospacedDigit().fontWeight(.medium).frame(width: 48, alignment: .leading)
            Text(entry.name).lineLimit(1).truncationMode(.middle)
            if entry.isKept {
                Image(systemName: "pin.fill").font(.caption2).foregroundStyle(.secondary)
                    .accessibilityLabel("Always kept")
            }
            Spacer(minLength: 8)
            Text(trailing ?? Wording.origin(entry)).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.vertical, 2)
    }
}

struct PortDetail: View {
    let entry: PortEntry
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Wording.detail(entry)).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button("Open") { model.open(entry) }
                Button("Copy URL") { model.copyURL(entry) }
                Button(entry.isKept ? "Stop Keeping" : "Always Keep") { model.setKept(entry, !entry.isKept) }
                Button("Stop", role: .destructive) { model.stop(entry) }
                if model.stopping.contains(entry.id) { ProgressView().controlSize(.small) }
            }
            .controlSize(.small)
            .disabled(model.stopping.contains(entry.id))
        }
    }
}
