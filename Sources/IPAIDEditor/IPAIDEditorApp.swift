import SwiftUI
#if canImport(AppCore)
import AppCore
#endif

@main
struct IPAIDEditorApp: App {
    init() {
        #if canImport(AppCore)
        // Proves the Rust core is linked. Remove once the app calls it for real.
        print("Rust core: \(coreVersion())")
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
