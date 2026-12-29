import PortierCore
import SwiftUI

struct SettingsView: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Stepper(
                "Forgotten after \(model.state.idleMinutes) minutes without use",
                value: Binding(get: { model.state.idleMinutes }, set: { model.setIdleMinutes($0) }),
                in: 5...240, step: 5)
            VStack(alignment: .leading, spacing: 6) {
                Text("Always Kept").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
                if model.state.kept.isEmpty {
                    Text("Nothing yet. Choose Always Keep on a port to add it here.").foregroundStyle(.secondary)
                }
                ForEach(model.state.kept) { item in
                    HStack {
                        Text(item.name).lineLimit(1)
                        Text(item.project ?? "").foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Button("Stop Keeping") { model.removeKept(item) }.controlSize(.small)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
