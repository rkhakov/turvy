import SwiftUI

/// A device with a tiny page that scrolls the way that device scrolls when the gesture goes down:
/// fingers down on the trackpad, or the wheel rolled toward the user.
struct DeviceTile: View {
    let symbol: String
    let title: String
    let direction: ScrollDirection

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 22, weight: .regular))
                    .frame(width: 28)
                Image(systemName: "arrow.down")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                MiniPage(direction: direction)
            }
            VStack(spacing: 1) {
                Text(title).font(.caption.weight(.semibold))
                Text(direction.title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(.fill.quaternary, in: .rect(cornerRadius: 12))
        .animation(.snappy, value: direction)
    }
}

/// A page whose lines slide the way the content moves, once on appear and once per direction change.
///
/// A one-shot animation on purpose: SwiftUI keeps the closed MenuBarExtra window alive,
/// and a continuous animation there kept redrawing at the display rate.
private struct MiniPage: View {
    let direction: ScrollDirection
    @State private var trigger = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 4.5) {
            ForEach(0..<7) { row in
                Capsule()
                    .fill(.secondary)
                    .frame(width: row % 3 == 2 ? 12 : 19, height: 2.5)
            }
        }
        .keyframeAnimator(initialValue: CGFloat.zero, trigger: trigger) { content, offset in
            content.offset(y: offset)
        } keyframes: { _ in
            // Natural: content follows the gesture down. Classic: the view moves down, so content goes up.
            CubicKeyframe(direction == .natural ? 7 : -7, duration: 0.35)
            SpringKeyframe(0, duration: 0.6, spring: .bouncy)
        }
        .frame(width: 30, height: 36)
        .background(.background, in: .rect(cornerRadius: 5))
        .clipShape(.rect(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.separator))
        .onAppear { trigger += 1 }
        .onChange(of: direction) { trigger += 1 }
        .accessibilityHidden(true)
    }
}
