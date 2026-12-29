import SwiftUI

@main
struct PortierApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            PopoverView(model: model)
        } label: {
            Image(systemName: model.suspected.isEmpty ? "door.left.hand.closed" : "door.left.hand.open")
            if !model.suspected.isEmpty { Text("\(model.suspected.count)") }
        }
        .menuBarExtraStyle(.window)
    }
}
