import SwiftUI

/// The glass pill shown while dictating: one glyph plus one line (up to 4) of text.
struct OverlayView: View {
    @Environment(AppCoordinator.self) private var app
    @Namespace private var namespace

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            if app.phase != .idle {
                GlassEffectContainer(spacing: 12) {
                    HStack(spacing: 10) {
                        glyph.frame(width: 20, height: 20)
                        label
                            .font(.callout)
                            .lineLimit(4)
                            .truncationMode(.head)  // keep the newest words visible
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(minWidth: 140, maxWidth: 420, minHeight: 44)
                    .glassEffect(.regular, in: isExpanded ? AnyShape(.rect(cornerRadius: 22)) : AnyShape(.capsule))
                    .glassEffectID("pill", in: namespace)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .frame(width: 460, height: 200, alignment: .bottom)
        .padding(.bottom, 20)
        .animation(.smooth(duration: 0.15), value: app.phase)
        .animation(.smooth, value: isExpanded)
    }

    private var isExpanded: Bool { app.phase == .recording && app.live.text.count > 48 }

    @ViewBuilder private var glyph: some View {
        switch app.phase {
        case .recording: LevelGlyph(level: app.level)
        case .finalizing: ProgressView().controlSize(.small)
        case .cleaning, .inserting: Image(systemName: "sparkles")
        case .done: Image(systemName: "checkmark")
        case .message: Image(systemName: "exclamationmark.triangle")
        case .idle: EmptyView()
        }
    }

    @ViewBuilder private var label: some View {
        switch app.phase {
        case .recording where app.isLoadingModels: Text("Loading").foregroundStyle(.secondary)
        case .recording where app.live.text.isEmpty: Text("Listening").foregroundStyle(.secondary)
        case .recording:
            Text("\(app.live.stableText) \(Text(app.live.unstableText).foregroundStyle(.secondary))")
        case .finalizing: Text("Transcribing")
        case .cleaning, .inserting: Text("Cleaning up")
        case .done: Text("Done")
        case .message(let message): Text(message)
        case .idle: EmptyView()
        }
    }
}

/// Five thin rounded bars driven by the microphone level, filled with the app icon's
/// gradient sliding across them. Plain shapes, no glass.
struct LevelGlyph: View {
    var level: Float
    private let weights: [Float] = [0.5, 0.8, 1.0, 0.8, 0.5]
    private let width: CGFloat = 20  // matches the glyph frame in OverlayView
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shimmer = false

    var body: some View {
        // The icon's blues (its indigo end reads purple at this size); brighter in dark mode to stand out on glass.
        let (a, b) = colorScheme == .dark
            ? (Color(red: 0.45, green: 0.75, blue: 1.0), Color(red: 0.33, green: 0.55, blue: 1.0))
            : (Color(red: 0.31, green: 0.64, blue: 1.0), Color(red: 0.20, green: 0.40, blue: 1.0))
        // a→b→a→b over 3 widths, shifted by one period (2 widths) so the loop is seamless.
        LinearGradient(colors: [a, b, a, b], startPoint: .leading, endPoint: .trailing)
            .frame(width: width * 3)
            .offset(x: shimmer ? -width * 2 : 0)
            .frame(width: width, alignment: .leading)
            .mask {
                HStack(spacing: 2) {
                    ForEach(weights.indices, id: \.self) { i in
                        Capsule()
                            .frame(width: 2.5, height: CGFloat(4 + 16 * min(1, level * weights[i])))
                    }
                }
                .frame(maxHeight: .infinity)
                .animation(.linear(duration: 0.05), value: level)
            }
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 2).repeatForever(autoreverses: false)) { shimmer = true }
            }
            .accessibilityLabel("Input level")
    }
}
