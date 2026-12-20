import Foundation

enum WidgetKind: String, Codable {
    case uebersichtJS   // .js / .jsx (drop-in Übersicht widget)
    case html           // .html standalone web widget
    case nativeClock    // Built-in ultra-low-power SwiftUI desktop widget
}

struct DesktopWidgetItem: Identifiable, Equatable {
    let id: String
    let name: String
    let kind: WidgetKind
    let entryFileURL: URL?
    let relativeEntryPath: String
    let contentHash: String
    let requestsShell: Bool
    var isEnabled: Bool
    var isShellApproved: Bool

    var needsShellApproval: Bool {
        requestsShell && !isShellApproved
    }
}
