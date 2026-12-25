import SwiftUI

@main
struct OpenChatiOSApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView().modifier(AppEnvironment(model: model))
        }
    }
}
