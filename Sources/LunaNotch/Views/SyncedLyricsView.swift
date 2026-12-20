import SwiftUI

final class LyricsHoverState: ObservableObject {
    @Published var hoveredLineID: Int?
}

struct SyncedLyricsView: View {
    let state: LyricsState
    let currentTime: Double
    let onSeek: (Double) -> Void

    @StateObject private var hoverState = LyricsHoverState()

    var body: some View {
        Group {
            switch state {
            case .idle:
                placeholderView(icon: "music.note", text: "Play a track to see synced lyrics")
            case .loading:
                VStack(spacing: 14) {
                    ProgressView()
                        .controlSize(.regular)
                        .tint(.white.opacity(0.7))
                    Text("Finding synced lyrics…")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            case .unavailable:
                placeholderView(icon: "quote.bubble", text: "No lyrics available for this track")
            case .plain(let lines):
                plainLyricsScroll(lines: lines)
            case .synced(let lines):
                syncedLyricsScroll(lines: lines)
            }
        }
    }

    private func placeholderView(icon: String, text: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.white.opacity(0.38))
            Text(text)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.white.opacity(0.48))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private func plainLyricsScroll(lines: [String]) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 20) {
                Spacer().frame(height: 60)
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.75))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer().frame(height: 120)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
        }
        .mask(edgeFadeMask)
    }

    private func syncedLyricsScroll(lines: [LyricLine]) -> some View {
        let activeIdx = LyricsService.activeLineIndex(in: lines, at: currentTime)

        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 20) {
                    Spacer().frame(height: 120)

                    ForEach(Array(lines.enumerated()), id: \.element.id) { idx, line in
                        let isActive = idx == activeIdx
                        let distance = activeIdx.map { idx - $0 } ?? idx

                        LyricLineRow(
                            line: line,
                            currentTime: currentTime,
                            isActive: isActive,
                            distance: distance,
                            isHovered: hoverState.hoveredLineID == line.id
                        )
                        .id(line.id)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            onSeek(line.startTime)
                        }
                        .onHover { hovering in
                            hoverState.hoveredLineID = hovering ? line.id : nil
                        }
                    }

                    Spacer().frame(height: 260)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
            }
            .mask(edgeFadeMask)
            .onChange(of: activeIdx) { _, newIndex in
                guard let newIndex, newIndex < lines.count else { return }
                withAnimation(.spring(response: 0.72, dampingFraction: 0.88)) {
                    proxy.scrollTo(lines[newIndex].id, anchor: UnitPoint(x: 0.5, y: 0.38))
                }
            }
            .onAppear {
                if let activeIdx, activeIdx < lines.count {
                    proxy.scrollTo(lines[activeIdx].id, anchor: UnitPoint(x: 0.5, y: 0.38))
                }
            }
        }
    }

    private var edgeFadeMask: some View {
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0.0),
                .init(color: .black, location: 0.14),
                .init(color: .black, location: 0.80),
                .init(color: .clear, location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}

/// Uses a single base font (`40pt`) and GPU-interpolated `scaleEffect` (`1.0` active vs `0.66` inactive)
/// so lines glide smoothly between large & small with zero text-reflow snapping.
private struct LyricLineRow: View {
    let line: LyricLine
    let currentTime: Double
    let isActive: Bool
    let distance: Int
    let isHovered: Bool

    private let baseFont = Font.system(size: 40, weight: .bold, design: .rounded)

    var body: some View {
        Group {
            if isActive {
                progressiveActiveText
                    .shadow(color: .white.opacity(0.20), radius: 14, x: 0, y: 0)
            } else {
                Text(line.text)
                    .font(baseFont)
                    .foregroundStyle(.white.opacity(inactiveOpacity))
            }
        }
        .multilineTextAlignment(.leading)
        .lineSpacing(4)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, isActive ? 8 : 0)
        .scaleEffect(targetScale, anchor: .leading)
        .blur(radius: blurRadius)
        .animation(.spring(response: 0.62, dampingFraction: 0.86), value: isActive)
        .animation(.easeOut(duration: 0.38), value: distance)
        .animation(.easeOut(duration: 0.18), value: isHovered)
    }

    private var targetScale: CGFloat {
        if isActive { return 1.0 }
        if isHovered { return 0.74 }
        let absDist = abs(distance)
        if absDist == 1 { return 0.68 }
        return 0.63
    }

    private var progressiveActiveText: Text {
        guard !line.words.isEmpty else {
            return Text(line.text)
                .font(baseFont)
                .foregroundColor(.white)
        }

        let t = currentTime
        return line.words.enumerated().reduce(Text("")) { partial, pair in
            let (idx, word) = pair
            let suffix = idx < line.words.count - 1 ? " " : ""
            let progress: Double
            if t >= word.endTime {
                progress = 1.0
            } else if t <= word.startTime {
                progress = 0.0
            } else {
                let span = max(word.endTime - word.startTime, 0.05)
                progress = (t - word.startTime) / span
            }
            let opacity = 0.40 + (0.60 * progress)
            let spanText = Text(word.text + suffix)
                .font(baseFont)
                .foregroundColor(.white.opacity(opacity))
            return partial + spanText
        }
    }

    private var inactiveOpacity: Double {
        if isHovered { return 0.72 }
        if distance < 0 {
            return max(0.14, 0.28 - Double(abs(distance) - 1) * 0.06)
        } else {
            return max(0.16, 0.36 - Double(distance - 1) * 0.06)
        }
    }

    private var blurRadius: CGFloat {
        if isActive || isHovered { return 0 }
        let absDist = abs(distance)
        if absDist <= 1 { return 0.7 }
        if absDist == 2 { return 1.4 }
        return min(CGFloat(absDist) * 0.8, 2.8)
    }
}
