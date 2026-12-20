import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum NotchTab: String, CaseIterable, Identifiable {
    case home = "Home"
    case shelf = "Shelf"
    case clipboard = "Clipboard"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .shelf: return "tray.fill"
        case .clipboard: return "doc.on.clipboard"
        }
    }
}

/// Flat monochrome Volume / Brightness / Keyboard HUD bar (zero glow, zero gradient).
struct HardwareHUDBanner: View {
    let metric: SystemHUDMetric

    private var iconName: String {
        switch metric {
        case .volume(let level, let isMuted):
            if isMuted || level <= 0.01 { return "speaker.slash.fill" }
            if level < 0.33 { return "speaker.wave.1.fill" }
            if level < 0.66 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        case .brightness:
            return "sun.max.fill"
        case .keyboardBrightness:
            return "light.max"
        }
    }

    private var progress: CGFloat {
        switch metric {
        case .volume(let level, let isMuted): return isMuted ? 0 : CGFloat(level)
        case .brightness(let level): return CGFloat(level)
        case .keyboardBrightness(let level): return CGFloat(level)
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: iconName)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 20)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.18))
                    Capsule()
                        .fill(.white)
                        .frame(width: max(0, geo.size.width * progress))
                }
            }
            .frame(height: 5)

            Text("\(Int(round(progress * 100)))%")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.65))
                .frame(width: 34, alignment: .trailing)
        }
    }
}

/// Clean monochrome Quick Share incoming/outgoing transfer view matching boring.notch.
struct QuickShareTransferBanner: View {
    let transfer: QuickShareTransfer
    let onAccept: () -> Void
    let onDecline: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.10))
                .frame(width: 40, height: 40)
                .overlay {
                    Image(systemName: transfer.isFinished ? "checkmark" : "arrow.down.doc")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white)
                }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(transfer.sender)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if !transfer.pin.isEmpty && transfer.isWaitingConsent {
                        Text("PIN \(transfer.pin)")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(.white.opacity(0.65))
                    }
                }

                if transfer.isActiveTransfer {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.16))
                            Capsule()
                                .fill(.white)
                                .frame(width: max(0, geo.size.width * transfer.progress))
                        }
                    }
                    .frame(height: 4)
                    Text("\(Int(transfer.progress * 100))% — \(transfer.summaryLabel)")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.55))
                        .lineLimit(1)
                } else {
                    Text(transfer.isFinished ? "Saved to Downloads — \(transfer.summaryLabel)" : transfer.summaryLabel)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if transfer.isWaitingConsent && transfer.isInbound {
                HStack(spacing: 8) {
                    Button("Decline", action: onDecline)
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.8))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                    Button("Accept", action: onAccept)
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
    }
}

/// Clean monochrome concentric AirDrop arcs icon (guaranteed to render on all macOS versions).
struct AirDropIconGlyph: View {
    var body: some View {
        ZStack {
            ForEach([9.5, 6.2, 3.0], id: \.self) { radius in
                AirDropArcShape(radius: radius)
                    .stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
            }
            Circle()
                .fill(Color.white.opacity(0.85))
                .frame(width: 2.5, height: 2.5)
        }
        .frame(width: 20, height: 20)
    }
}

private struct AirDropArcShape: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addArc(
            center: CGPoint(x: rect.midX, y: rect.midY),
            radius: radius,
            startAngle: .degrees(135),
            endAngle: .degrees(405),
            clockwise: false
        )
        return path
    }
}

/// boring.notch 1-to-1 Shelf layout: side-by-side drop zones for Quick Share, AirDrop, and Shelf.
/// Clicking or dropping onto Quick Share opens the inline nearby device picker right inside Shelf.
struct NotchShelfTabView: View {
    @ObservedObject var shelf: ShelfManager
    @ObservedObject var quickShare: QuickShareService
    let enableQuickShare: Bool
    let showQuickSharePicker: Bool
    let pendingQuickShareFiles: [URL]
    let onOpenQuickShare: ([URL]) -> Void
    let onCloseQuickShare: () -> Void

    var body: some View {
        if showQuickSharePicker && enableQuickShare {
            NotchQuickShareInlineView(
                quickShare: quickShare,
                shelf: shelf,
                pendingFiles: pendingQuickShareFiles,
                onBack: onCloseQuickShare
            )
        } else {
            HStack(spacing: 12) {
                if enableQuickShare {
                    dropActionBox(
                        title: "Quick Share",
                        onDropURLs: { urls in onOpenQuickShare(urls) },
                        onTap: { onOpenQuickShare([]) }
                    ) {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    .frame(width: 108)
                }

                dropActionBox(
                    title: "AirDrop",
                    onDropURLs: { urls in shelf.airDropURLs(urls) },
                    onTap: {
                        let files = shelf.items.compactMap(\.fileURL)
                        if files.isEmpty {
                            pickAndAirDrop()
                        } else {
                            shelf.airDropAllFiles()
                        }
                    }
                ) {
                    AirDropIconGlyph()
                }
                .frame(width: 100)

                // Main Shelf Drop Panel (exact boring.notch dashed RoundedRectangle)
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(
                        Color.white.opacity(0.14),
                        style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [8])
                    )
                    .overlay {
                        shelfPanelContent
                            .padding(10)
                    }
                    .contentShape(Rectangle())
                    .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                        extractURLs(from: providers) { urls in
                            if !urls.isEmpty { shelf.addFiles(urls) }
                        }
                        return true
                    }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func pickAndAirDrop() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Send via AirDrop"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, !panel.urls.isEmpty {
            shelf.airDropURLs(panel.urls)
        }
    }

    private func dropActionBox<Icon: View>(
        title: String,
        onDropURLs: @escaping ([URL]) -> Void,
        onTap: @escaping () -> Void,
        @ViewBuilder icon: () -> Icon
    ) -> some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(
                Color.white.opacity(0.14),
                style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [8])
            )
            .overlay {
                VStack(spacing: 6) {
                    icon()
                    Text(title)
                        .font(.system(size: 11.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.gray)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                extractURLs(from: providers) { urls in
                    if !urls.isEmpty { onDropURLs(urls) }
                }
                return true
            }
    }

    private var shelfPanelContent: some View {
        Group {
            if shelf.items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "tray.and.arrow.down.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.white.opacity(0.75))
                    Text(shelf.statusBanner ?? "Drop files here")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(.gray)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(shelf.statusBanner ?? "Shelf (\(shelf.items.count))")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.gray)
                            .lineLimit(1)
                        Spacer()
                        Button { shelf.zipShelfFiles() } label: {
                            Image(systemName: "doc.zipper")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.7))
                        }
                        .buttonStyle(.plain)
                        .help("Zip all files")

                        Button { shelf.clearAll() } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.55))
                        }
                        .buttonStyle(.plain)
                        .help("Clear shelf")
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(shelf.items.prefix(10)) { item in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 4) {
                                        Image(systemName: item.isImageFile ? "photo" : (item.kind == .url ? "link" : "doc.fill"))
                                            .font(.system(size: 12))
                                            .foregroundStyle(.white.opacity(0.85))
                                        Spacer(minLength: 0)
                                        Button { shelf.remove(item) } label: {
                                            Image(systemName: "xmark")
                                                .font(.system(size: 8, weight: .semibold))
                                                .foregroundStyle(.white.opacity(0.45))
                                        }
                                        .buttonStyle(.plain)
                                    }

                                    Text(item.title)
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.9))
                                        .lineLimit(1)

                                    HStack(spacing: 7) {
                                        Button { shelf.openItem(item) } label: {
                                            Image(systemName: "arrow.up.forward.square")
                                                .font(.system(size: 10))
                                        }
                                        .buttonStyle(.plain)
                                        .help("Open")

                                        if item.kind == .file {
                                            Button { shelf.quickLookItem(item) } label: {
                                                Image(systemName: "eye")
                                                    .font(.system(size: 10))
                                            }
                                            .buttonStyle(.plain)
                                            .help("Quick Look")
                                        }

                                        if item.isImageFile {
                                            Button { shelf.removeBackground(for: item) } label: {
                                                Image(systemName: "wand.and.stars")
                                                    .font(.system(size: 10))
                                            }
                                            .buttonStyle(.plain)
                                            .help("Remove background")
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .foregroundStyle(.white.opacity(0.6))
                                }
                                .padding(8)
                                .frame(width: 106, height: 68)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .onDrag {
                                    if let url = item.fileURL {
                                        return NSItemProvider(object: url as NSURL)
                                    }
                                    return NSItemProvider(object: item.pathOrContent as NSString)
                                }
                                .contextMenu {
                                    if item.kind == .file {
                                        Button("Quick Look") { shelf.quickLookItem(item) }
                                        if enableQuickShare, let url = item.fileURL {
                                            Button("Send via Quick Share") { onOpenQuickShare([url]) }
                                        }
                                        Button("Send via AirDrop") { shelf.airDropItem(item) }
                                    }
                                    if item.isImageFile {
                                        Divider()
                                        Button("Remove Background (Offline)") { shelf.removeBackground(for: item) }
                                        Menu("Convert & Strip Metadata") {
                                            ForEach(ShelfImageFormat.allCases, id: \.rawValue) { fmt in
                                                Button("Export as \(fmt.rawValue)") {
                                                    shelf.convertImage(item, to: fmt)
                                                }
                                            }
                                        }
                                    }
                                    Divider()
                                    Button("Remove from Shelf", role: .destructive) { shelf.remove(item) }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func extractURLs(from providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) {
        let group = DispatchGroup()
        var urls: [URL] = []
        let lock = NSLock()
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    lock.lock(); urls.append(url); lock.unlock()
                } else if let url = item as? URL {
                    lock.lock(); urls.append(url); lock.unlock()
                }
            }
        }
        group.notify(queue: .main) { completion(urls) }
    }
}

/// Inline monochrome Quick Share picker opened inside the Shelf section.
struct NotchQuickShareInlineView: View {
    @ObservedObject var quickShare: QuickShareService
    @ObservedObject var shelf: ShelfManager
    let pendingFiles: [URL]
    let onBack: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button(action: onBack) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("Shelf")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(.gray)
                }
                .buttonStyle(.plain)

                Text(pendingFiles.isEmpty ? "Quick Share" : "Send \(pendingFiles.count) file\(pendingFiles.count == 1 ? "" : "s")")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))

                Spacer()

                Button(quickShare.isVisible ? "Visible" : "Hidden") {
                    quickShare.setVisible(!quickShare.isVisible)
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(quickShare.isVisible ? .white : .gray)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }

            if let err = quickShare.statusMessage {
                Text(err)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.gray)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else if quickShare.discoveredDevices.isEmpty {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(
                        Color.white.opacity(0.12),
                        style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [8])
                    )
                    .overlay {
                        VStack(spacing: 6) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(.white.opacity(0.75))
                            Text("Waiting for nearby Android or Windows Quick Share devices on Wi-Fi")
                                .font(.system(size: 11.5, design: .rounded))
                                .foregroundStyle(.gray)
                        }
                    }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(quickShare.discoveredDevices) { device in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 6) {
                                    Image(systemName: device.iconName)
                                        .font(.system(size: 13))
                                        .foregroundStyle(.white.opacity(0.85))
                                    Text(device.name)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                }

                                HStack(spacing: 6) {
                                    if !pendingFiles.isEmpty {
                                        Button("Send Now") {
                                            quickShare.sendFiles(pendingFiles, to: device)
                                            onBack()
                                        }
                                        .buttonStyle(.plain)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(.black)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(Color.white, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    } else {
                                        Button("Send File…") {
                                            quickShare.pickAndSendFiles(to: device)
                                        }
                                        .buttonStyle(.plain)
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(.black)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(Color.white, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                                        let shelfFiles = shelf.items.compactMap(\.fileURL)
                                        if !shelfFiles.isEmpty {
                                            Button("Shelf") {
                                                quickShare.sendFiles(shelfFiles, to: device)
                                            }
                                            .buttonStyle(.plain)
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundStyle(.white.opacity(0.85))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                        }
                                    }
                                }
                            }
                            .padding(11)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { quickShare.startDiscovery() }
        .onDisappear { quickShare.stopDiscovery() }
    }
}

/// Compact monochrome Calendar & Reminders column rendered on the right side of the Home tab (matching boring.notch).
struct NotchCalendarColumnView: View {
    @ObservedObject var calendar: CalendarService

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Date(), format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.gray)

            if !calendar.isAuthorized {
                Text("Enable Calendar access in System Settings")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.45))
            } else if calendar.upcomingEvents.isEmpty && calendar.todayReminders.isEmpty {
                Text("No upcoming events")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.45))
            } else {
                ForEach(calendar.upcomingEvents.prefix(3)) { ev in
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(.white.opacity(0.6))
                            .frame(width: 2.5, height: 12)
                        Text(ev.title)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if let url = ev.meetingURL {
                            Button("Join") {
                                NSWorkspace.shared.open(url)
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        } else {
                            Text(ev.isAllDay ? "All day" : Self.timeFormatter.string(from: ev.startDate))
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(.gray)
                        }
                    }
                }
                ForEach(calendar.todayReminders.prefix(2)) { rem in
                    Button {
                        calendar.toggleReminderCompletion(id: rem.id)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: rem.isCompleted ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 10))
                                .foregroundStyle(.white.opacity(0.65))
                            Text(rem.title)
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.8))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Clean monochrome Clipboard History + Quick Scratchpad tab.
struct NotchClipboardTabView: View {
    @ObservedObject var clipboard: ClipboardManager
    @ObservedObject var scratchpad: ScratchpadManager
    let showNotes: Bool
    let onToggleNotes: (Bool) -> Void

    var body: some View {
        let items = clipboard.sortedEntries
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button("Clipboard (\(items.count))") { onToggleNotes(false) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: showNotes ? .medium : .semibold))
                    .foregroundStyle(showNotes ? .gray : .white)

                Button("Notes") { onToggleNotes(true) }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: showNotes ? .semibold : .medium))
                    .foregroundStyle(showNotes ? .white : .gray)

                Spacer()

                if showNotes {
                    if !scratchpad.text.isEmpty {
                        Button("Clear") { scratchpad.clear() }
                            .buttonStyle(.plain)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.gray)
                    }
                } else if items.contains(where: { !$0.isPinned }) {
                    Button("Clear") { clipboard.clearUnpinned() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.gray)
                }
            }

            if showNotes {
                ZStack(alignment: .topLeading) {
                    if scratchpad.text.isEmpty {
                        Text("Quick scratchpad… auto-saved locally")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.white.opacity(0.35))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $scratchpad.text)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.92))
                        .scrollContentBackground(.hidden)
                        .padding(6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else if items.isEmpty {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(
                        Color.white.opacity(0.12),
                        style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [8])
                    )
                    .overlay {
                        VStack(spacing: 6) {
                            Image(systemName: "doc.on.clipboard")
                                .font(.system(size: 17, weight: .medium))
                                .foregroundStyle(.white.opacity(0.75))
                            Text("Copy text or links to keep up to 10 items here")
                                .font(.system(size: 11.5, design: .rounded))
                                .foregroundStyle(.gray)
                        }
                    }
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(items) { entry in
                            let justCopied = (clipboard.copiedFlashID == entry.id)
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 6) {
                                    Image(systemName: entry.isURL ? "link" : "text.alignleft")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.gray)
                                    Spacer(minLength: 0)
                                    Button { clipboard.togglePin(entry) } label: {
                                        Image(systemName: entry.isPinned ? "pin.fill" : "pin")
                                            .font(.system(size: 10))
                                            .foregroundStyle(entry.isPinned ? .white : .gray)
                                    }
                                    .buttonStyle(.plain)
                                    .help(entry.isPinned ? "Unpin" : "Pin")

                                    Button { clipboard.remove(entry) } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(.gray)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Delete")
                                }

                                Text(entry.preview)
                                    .font(.system(size: 11, weight: .regular))
                                    .foregroundStyle(.white.opacity(0.9))
                                    .lineLimit(3)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

                                Text(justCopied ? "Copied" : (entry.isPinned ? "Pinned" : "Click to copy"))
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(justCopied ? .white : .gray)
                            }
                            .padding(9)
                            .frame(width: 144, height: 92)
                            .background(
                                Color.white.opacity(justCopied ? 0.16 : 0.08),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .contentShape(Rectangle())
                            .onTapGesture {
                                clipboard.copyToPasteboard(entry)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Live Camera Mirror view — starts AVCaptureSession on appear and stops immediately on disappear.
struct NotchMirrorTabView: View {
    @ObservedObject var camera: CameraMirrorService

    var body: some View {
        ZStack {
            if camera.permissionDenied {
                Text("Camera access denied")
                    .font(.system(size: 11))
                    .foregroundStyle(.gray)
            } else {
                CameraPreviewRepresentable(session: camera.session)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { camera.startPreview() }
        .onDisappear { camera.stopPreview() }
    }
}

/// Clean monochrome Focus / Pomodoro timer column rendered inside the expanded notch.
struct NotchFocusTimerView: View {
    @ObservedObject var timer: FocusTimerService

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(timer.isCompleted ? "Done" : "Focus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.gray)
                Spacer()
                HStack(spacing: 4) {
                    ForEach([5, 15, 25, 50], id: \.self) { mins in
                        Button("\(mins)m") { timer.selectPreset(minutes: mins) }
                            .buttonStyle(.plain)
                            .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(timer.totalSeconds == mins * 60 ? .white : .gray)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(
                                timer.totalSeconds == mins * 60 ? Color.white.opacity(0.14) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                            )
                    }
                }
            }

            Text(timer.formattedRemaining)
                .font(.system(size: 28, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.15))
                    Capsule().fill(.white).frame(width: max(0, geo.size.width * timer.progress))
                }
            }
            .frame(height: 3.5)

            HStack(spacing: 8) {
                Button(timer.isRunning ? "Pause" : "Start") { timer.startOrPause() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                Button("Reset") { timer.reset() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.gray)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Monochrome imminent meeting banner ("Standup in 3m" + 1-click Join).
struct ImminentMeetingBanner: View {
    let event: LunaNotchCalendarEvent
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "calendar")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)

            VStack(alignment: .leading, spacing: 2) {
                Text(event.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                let mins = event.minutesUntilStart
                Text(mins == 0 ? "Starting now" : "In \(mins) min")
                    .font(.system(size: 11))
                    .foregroundStyle(.gray)
            }

            Spacer(minLength: 6)

            if let url = event.meetingURL {
                Button("Join") {
                    NSWorkspace.shared.open(url)
                    onDismiss()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.black)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.gray)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
        }
    }
}
