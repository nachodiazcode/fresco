import SwiftUI

struct FrescoApp: App {
    var body: some Scene {
        WindowGroup {
            StudioView()
                .frame(minWidth: 1180, minHeight: 680)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1320, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {}
            // Visualización › las dos vistas, siempre a mano aunque la ventana no muestre el selector.
            // ⌘0 va y vuelve entre las dos vistas (⌘1…⌘9 son las escenas).
            CommandGroup(before: .toolbar) {
                Button("Cambiar de vista") { StudioLayoutMode.requestToggle() }
                    .keyboardShortcut("0", modifiers: .command)
                Button("Vista de paneles") { StudioLayoutMode.request(.obs) }
                Button("Vista clásica") { StudioLayoutMode.request(.classic) }
                Divider()
            }
        }
    }
}
