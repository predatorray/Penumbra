import SwiftUI
import UIKit

@main
struct PenumbraApp: App {
    @State private var store = ProjectStore()
    @State private var settings = AppSettings()

    var body: some Scene {
        WindowGroup {
            LibraryView(store: store, settings: settings)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .task {
                    #if DEBUG
                    DemoPhoto.addIfAsked(to: store)
                    #endif
                    // The larger models are only worth keeping while there is room for them.
                    let warnings = NotificationCenter.default.notifications(named: UIApplication.didReceiveMemoryWarningNotification)
                    for await _ in warnings.map({ _ in () }) {
                        await ModelLibrary.shared.unloadAll()
                    }
                }
        }
    }
}
