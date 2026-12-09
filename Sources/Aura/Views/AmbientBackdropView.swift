import AppKit
import SwiftUI

/// Wraps the real-time Apple Music-style Metal domain-warped fluid backdrop.
struct AmbientBackdropView: View {
    let blurredBackdrop: NSImage?
    let trackID: String

    var body: some View {
        AppleMusicMetalBackdrop(image: blurredBackdrop, trackID: trackID)
            .ignoresSafeArea()
    }
}
