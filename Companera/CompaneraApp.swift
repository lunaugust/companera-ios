import SwiftUI

@main
struct CompaneraApp: App {
    var body: some Scene {
        WindowGroup {
#if MODEL_PROBE
            ModelProbeView()
#else
            ChatView()
#endif
        }
    }
}
