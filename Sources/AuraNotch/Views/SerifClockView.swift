import SwiftUI

/// Futuristic wide-tracked Anurati/Mond-style geometric time-only header.
struct SerifClockView: View {
    let compact: Bool

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df
    }()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15.0)) { context in
            let timeStr = Self.timeFormatter.string(from: context.date)

            AnuratiWordView(
                text: timeStr,
                glyphHeight: compact ? 38 : 48,
                letterSpacing: compact ? 20 : 26,
                strokeWidth: compact ? 5.0 : 6.2
            )
            .foregroundStyle(.white.opacity(0.95))
            .shadow(color: .black.opacity(0.32), radius: 12, x: 0, y: 3)
        }
    }
}

/// Renders crisp geometric Anurati-style uppercase vector glyphs for all 7 weekdays
/// (M O N D A Y, T U E S D A Y, W E D N E S D A Y, T H U R S D A Y, F R I D A Y, S A T U R D A Y, S U N D A Y).
private struct AnuratiWordView: View {
    let text: String
    let glyphHeight: CGFloat
    let letterSpacing: CGFloat
    let strokeWidth: CGFloat

    var body: some View {
        HStack(spacing: letterSpacing) {
            ForEach(Array(text.enumerated()), id: \.offset) { _, ch in
                AnuratiGlyph(character: ch)
                    .stroke(
                        .primary,
                        style: StrokeStyle(lineWidth: strokeWidth, lineCap: .square, lineJoin: .miter)
                    )
                    .frame(width: glyphWidth(for: ch), height: glyphHeight)
            }
        }
    }

    private func glyphWidth(for ch: Character) -> CGFloat {
        switch ch {
        case ":": return glyphHeight * 0.16
        case "1": return glyphHeight * 0.42
        case "I": return glyphHeight * 0.20
        case "M", "W": return glyphHeight * 1.15
        case "0", "2", "3", "4", "5", "6", "7", "8", "9": return glyphHeight * 0.78
        default: return glyphHeight * 0.90
        }
    }
}

private struct AnuratiGlyph: Shape {
    let character: Character

    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        var p = Path()

        switch character {
        case "M":
            // Signature Anurati chevron M
            p.move(to: CGPoint(x: 0, y: h * 0.08))
            p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.62))
            p.addLine(to: CGPoint(x: w, y: h * 0.08))
            p.move(to: CGPoint(x: w, y: h * 0.08))
            p.addLine(to: CGPoint(x: w, y: h))
            p.move(to: CGPoint(x: 0, y: h * 0.52))
            p.addLine(to: CGPoint(x: 0, y: h))

        case "O":
            // Clean geometric circle
            let d = min(w, h)
            let ovalRect = CGRect(x: (w - d) / 2, y: (h - d) / 2, width: d, height: d)
            p.addEllipse(in: ovalRect)

        case "N":
            // Signature diagonal-cut N
            p.move(to: CGPoint(x: 0, y: h))
            p.addLine(to: CGPoint(x: 0, y: h * 0.08))
            p.addLine(to: CGPoint(x: w, y: h * 0.92))
            p.addLine(to: CGPoint(x: w, y: 0))

        case "D":
            // Signature open-left curved D
            p.move(to: CGPoint(x: w * 0.14, y: 0))
            p.addLine(to: CGPoint(x: w * 0.48, y: 0))
            p.addArc(
                center: CGPoint(x: w * 0.48, y: h * 0.5),
                radius: h * 0.5,
                startAngle: .degrees(-90),
                endAngle: .degrees(90),
                clockwise: false
            )
            p.addLine(to: CGPoint(x: w * 0.14, y: h))

        case "A":
            // Signature crossbar-less futuristic chevron A
            p.move(to: CGPoint(x: 0, y: h))
            p.addLine(to: CGPoint(x: w * 0.5, y: 0))
            p.addLine(to: CGPoint(x: w, y: h))

        case "Y":
            // Signature split futuristic Y
            p.move(to: CGPoint(x: 0, y: 0))
            p.addLine(to: CGPoint(x: w * 0.46, y: h * 0.52))
            p.move(to: CGPoint(x: w, y: 0))
            p.addLine(to: CGPoint(x: w * 0.34, y: h))

        case "T":
            p.move(to: CGPoint(x: 0, y: 0))
            p.addLine(to: CGPoint(x: w, y: 0))
            p.move(to: CGPoint(x: w * 0.5, y: h * 0.24))
            p.addLine(to: CGPoint(x: w * 0.5, y: h))

        case "U":
            p.move(to: CGPoint(x: 0, y: 0))
            p.addLine(to: CGPoint(x: 0, y: h * 0.56))
            p.addArc(
                center: CGPoint(x: w * 0.5, y: h * 0.56),
                radius: w * 0.5,
                startAngle: .degrees(180),
                endAngle: .degrees(0),
                clockwise: true
            )
            p.addLine(to: CGPoint(x: w, y: 0))

        case "E":
            p.move(to: CGPoint(x: w, y: 0))
            p.addLine(to: CGPoint(x: 0, y: 0))
            p.move(to: CGPoint(x: 0, y: h * 0.5))
            p.addLine(to: CGPoint(x: w * 0.78, y: h * 0.5))
            p.move(to: CGPoint(x: 0, y: h))
            p.addLine(to: CGPoint(x: w, y: h))

        case "S":
            p.move(to: CGPoint(x: w * 0.92, y: h * 0.16))
            p.addCurve(
                to: CGPoint(x: w * 0.14, y: h * 0.24),
                control1: CGPoint(x: w * 0.76, y: -h * 0.06),
                control2: CGPoint(x: w * 0.16, y: -h * 0.02)
            )
            p.addCurve(
                to: CGPoint(x: w * 0.88, y: h * 0.76),
                control1: CGPoint(x: w * 0.12, y: h * 0.50),
                control2: CGPoint(x: w * 0.90, y: h * 0.48)
            )
            p.addCurve(
                to: CGPoint(x: w * 0.08, y: h * 0.84),
                control1: CGPoint(x: w * 0.86, y: h * 1.04),
                control2: CGPoint(x: w * 0.24, y: h * 1.04)
            )

        case "W":
            p.move(to: CGPoint(x: 0, y: 0))
            p.addLine(to: CGPoint(x: w * 0.25, y: h))
            p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.36))
            p.addLine(to: CGPoint(x: w * 0.75, y: h))
            p.addLine(to: CGPoint(x: w, y: 0))

        case "H":
            p.move(to: CGPoint(x: 0, y: 0))
            p.addLine(to: CGPoint(x: 0, y: h))
            p.move(to: CGPoint(x: w, y: 0))
            p.addLine(to: CGPoint(x: w, y: h))
            p.move(to: CGPoint(x: w * 0.22, y: h * 0.5))
            p.addLine(to: CGPoint(x: w * 0.78, y: h * 0.5))

        case "R":
            p.move(to: CGPoint(x: 0, y: h))
            p.addLine(to: CGPoint(x: 0, y: 0))
            p.addLine(to: CGPoint(x: w * 0.56, y: 0))
            p.addArc(
                center: CGPoint(x: w * 0.56, y: h * 0.28),
                radius: h * 0.28,
                startAngle: .degrees(-90),
                endAngle: .degrees(90),
                clockwise: false
            )
            p.addLine(to: CGPoint(x: w * 0.22, y: h * 0.56))
            p.move(to: CGPoint(x: w * 0.54, y: h * 0.56))
            p.addLine(to: CGPoint(x: w, y: h))

        case "F":
            p.move(to: CGPoint(x: 0, y: h))
            p.addLine(to: CGPoint(x: 0, y: 0))
            p.addLine(to: CGPoint(x: w, y: 0))
            p.move(to: CGPoint(x: w * 0.20, y: h * 0.5))
            p.addLine(to: CGPoint(x: w * 0.78, y: h * 0.5))

        case "I":
            p.move(to: CGPoint(x: w * 0.5, y: 0))
            p.addLine(to: CGPoint(x: w * 0.5, y: h))

        // MARK: - Futuristic Geometric Anurati-Style Digits (0–9, :)

        case "0":
            let r = min(w, h) * 0.48
            p.addRoundedRect(
                in: CGRect(x: 0, y: 0, width: w, height: h),
                cornerSize: CGSize(width: r, height: r)
            )

        case "1":
            p.move(to: CGPoint(x: w * 0.18, y: h * 0.18))
            p.addLine(to: CGPoint(x: w * 0.62, y: 0))
            p.move(to: CGPoint(x: w * 0.62, y: h * 0.20))
            p.addLine(to: CGPoint(x: w * 0.62, y: h))

        case "2":
            // Open futuristic curve + detached flat base
            p.move(to: CGPoint(x: w * 0.08, y: h * 0.24))
            p.addCurve(
                to: CGPoint(x: w * 0.92, y: h * 0.26),
                control1: CGPoint(x: w * 0.14, y: -h * 0.04),
                control2: CGPoint(x: w * 0.92, y: -h * 0.04)
            )
            p.addCurve(
                to: CGPoint(x: w * 0.06, y: h),
                control1: CGPoint(x: w * 0.92, y: h * 0.52),
                control2: CGPoint(x: w * 0.28, y: h * 0.72)
            )
            p.move(to: CGPoint(x: w * 0.28, y: h))
            p.addLine(to: CGPoint(x: w, y: h))

        case "3":
            // Open-left futuristic 3 with detached middle bar
            p.move(to: CGPoint(x: w * 0.10, y: 0))
            p.addLine(to: CGPoint(x: w * 0.60, y: 0))
            p.addArc(
                center: CGPoint(x: w * 0.60, y: h * 0.24),
                radius: h * 0.24,
                startAngle: .degrees(-90),
                endAngle: .degrees(90),
                clockwise: false
            )
            p.move(to: CGPoint(x: w * 0.26, y: h * 0.48))
            p.addLine(to: CGPoint(x: w * 0.60, y: h * 0.48))
            p.addArc(
                center: CGPoint(x: w * 0.60, y: h * 0.74),
                radius: h * 0.26,
                startAngle: .degrees(-90),
                endAngle: .degrees(90),
                clockwise: false
            )
            p.addLine(to: CGPoint(x: w * 0.08, y: h))

        case "4":
            // Sharp geometric chevron 4 with open vertical stem
            p.move(to: CGPoint(x: w * 0.70, y: 0))
            p.addLine(to: CGPoint(x: 0, y: h * 0.68))
            p.addLine(to: CGPoint(x: w, y: h * 0.68))
            p.move(to: CGPoint(x: w * 0.74, y: h * 0.36))
            p.addLine(to: CGPoint(x: w * 0.74, y: h))

        case "5":
            // Detached top bar + open lower arc
            p.move(to: CGPoint(x: w * 0.94, y: 0))
            p.addLine(to: CGPoint(x: w * 0.14, y: 0))
            p.move(to: CGPoint(x: w * 0.14, y: h * 0.20))
            p.addLine(to: CGPoint(x: w * 0.10, y: h * 0.46))
            p.addLine(to: CGPoint(x: w * 0.56, y: h * 0.46))
            p.addArc(
                center: CGPoint(x: w * 0.56, y: h * 0.73),
                radius: h * 0.27,
                startAngle: .degrees(-90),
                endAngle: .degrees(90),
                clockwise: false
            )
            p.addLine(to: CGPoint(x: w * 0.08, y: h))

        case "6":
            // Sweeping geometric arc into lower circle
            p.move(to: CGPoint(x: w * 0.74, y: 0))
            p.addCurve(
                to: CGPoint(x: w * 0.06, y: h * 0.68),
                control1: CGPoint(x: w * 0.28, y: h * 0.14),
                control2: CGPoint(x: w * 0.06, y: h * 0.40)
            )
            let d = min(w * 0.88, h * 0.54)
            p.addEllipse(in: CGRect(x: (w - d) * 0.5, y: h - d, width: d, height: d))

        case "7":
            // Flat top bar + detached diagonal slash
            p.move(to: CGPoint(x: 0, y: 0))
            p.addLine(to: CGPoint(x: w, y: 0))
            p.move(to: CGPoint(x: w * 0.88, y: h * 0.18))
            p.addLine(to: CGPoint(x: w * 0.28, y: h))

        case "8":
            // Stacked crisp geometric ovals
            let topD = min(w * 0.76, h * 0.44)
            let botD = min(w * 0.88, h * 0.52)
            p.addEllipse(in: CGRect(x: (w - topD) * 0.5, y: 0, width: topD, height: topD))
            p.addEllipse(in: CGRect(x: (w - botD) * 0.5, y: h - botD, width: botD, height: botD))

        case "9":
            // Upper geometric circle + sweeping tail
            let d = min(w * 0.88, h * 0.54)
            p.addEllipse(in: CGRect(x: (w - d) * 0.5, y: 0, width: d, height: d))
            p.move(to: CGPoint(x: w * 0.94, y: h * 0.32))
            p.addCurve(
                to: CGPoint(x: w * 0.26, y: h),
                control1: CGPoint(x: w * 0.94, y: h * 0.62),
                control2: CGPoint(x: w * 0.72, y: h * 0.86)
            )

        case ":":
            // Two crisp vertical geometric ticks
            p.move(to: CGPoint(x: w * 0.5, y: h * 0.26))
            p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.34))
            p.move(to: CGPoint(x: w * 0.5, y: h * 0.66))
            p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.74))

        default:
            break
        }
        return p
    }
}
