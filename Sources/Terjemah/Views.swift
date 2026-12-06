import AppKit
import SwiftUI

/// Lingo's logo, from the app icon (scripts/make-icon.swift draws it).
struct AppGlyph: View {
    var size: CGFloat = 26

    var body: some View {
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .interpolation(.high)
            // The icon file has a margin around its rounded square; let it spill so the square is `size`.
            .frame(width: size * 1.24, height: size * 1.24)
            .frame(width: size, height: size)
    }
}

struct Chip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 22)
            .background(Capsule().fill(.quaternary))
            .foregroundStyle(.secondary)
    }
}

/// Five bars that move with the loudness of the sound.
struct LevelBars: View {
    let level: Float
    var color: Color = .red
    private let weights: [CGFloat] = [0.55, 0.85, 1.0, 0.75, 0.5]

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(0 ..< weights.count, id: \.self) { index in
                Capsule()
                    .fill(color)
                    .frame(width: 3, height: height(for: index))
            }
        }
        .frame(height: 20)
        .animation(.easeOut(duration: 0.12), value: level)
        .accessibilityHidden(true)
    }

    private func height(for index: Int) -> CGFloat {
        let loudness = CGFloat(min(1, max(0.1, level)))
        return max(4, 20 * loudness * weights[index])
    }
}
