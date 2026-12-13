import SwiftUI

// Shared look: Liquid Glass on iOS 26, frosted material on older versions,
// press feedback and an ambient glow that follows what Claude is doing.

extension View {
    /// Liquid Glass surface (iOS 26), frosted material before
    @ViewBuilder
    func liquidGlass<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(glassStyle(tint: tint, interactive: interactive), in: shape)
        } else {
            self
                .background(.ultraThinMaterial, in: shape)
                .background((tint ?? .clear).opacity(0.35), in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.08), lineWidth: 1))
        }
    }
}

@available(iOS 26.0, *)
private func glassStyle(tint: Color?, interactive: Bool) -> Glass {
    var glass = Glass.regular
    if let tint { glass = glass.tint(tint) }
    if interactive { glass = glass.interactive() }
    return glass
}

/// Pressed buttons shrink a little: the app feels like it's listening to your finger.
/// Press and release are quick (under 200 ms) and never bounce.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.94

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(.spring(duration: 0.18, bounce: 0), value: configuration.isPressed)
    }
}

/// Soft coloured light behind the glass, tinted by Claude's state
struct AmbientBackground: View {
    let state: VoiceState

    var body: some View {
        ZStack {
            Color.black
            RadialGradient(colors: [glow.opacity(0.32), .clear],
                           center: .top, startRadius: 0, endRadius: 460)
            RadialGradient(colors: [glow.opacity(0.16), .clear],
                           center: .bottom, startRadius: 0, endRadius: 380)
        }
        .ignoresSafeArea()
        .animation(.smooth(duration: 0.6), value: state)
    }

    private var glow: Color {
        switch state {
        case .listening: return Color(red: 1, green: 0.32, blue: 0.3)
        case .thinking: return Color(red: 0.62, green: 0.45, blue: 1)
        case .speaking: return Color(red: 0.3, green: 0.6, blue: 1)
        case .disconnected: return Color(white: 0.4)
        case .idle: return Color(red: 217/255, green: 119/255, blue: 87/255)
        }
    }
}

extension AnyTransition {
    /// Messages arrive from slightly below and slightly smaller, never from nothing
    static func bubble(fromTrailing: Bool) -> AnyTransition {
        .asymmetric(
            insertion: .opacity
                .combined(with: .scale(scale: 0.94, anchor: fromTrailing ? .bottomTrailing : .bottomLeading))
                .combined(with: .offset(y: 8)),
            removal: .opacity
        )
    }
}
