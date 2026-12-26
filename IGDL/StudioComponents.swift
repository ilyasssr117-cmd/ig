import SwiftUI

/// App background with a soft red light. Never intercepts taps.
struct StudioBackdrop: View {
    var body: some View {
        Theme.bg.ignoresSafeArea()
    }
}

struct StudioMark: View {
    var compact: Bool = false

    var body: some View {
        HStack(spacing: compact ? 7 : 10) {
            ZStack {
                RoundedRectangle(cornerRadius: compact ? 10 : 13, style: .continuous)
                    .fill(LinearGradient(
                        colors: [Theme.red, Theme.redDark],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "waveform.path")
                    .font(.system(size: compact ? 15 : 19, weight: .bold))
                    .foregroundColor(.white)
            }
            .frame(width: compact ? 34 : 42, height: compact ? 34 : 42)
            VStack(alignment: .leading, spacing: 1) {
                Text("IGDL")
                    .font(.system(size: compact ? 15 : 17, weight: .bold))
                    .foregroundColor(Theme.text)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("IGDL")
    }
}

struct StudioEyebrow: View {
    var text: String
    var color: Color = Theme.accent

    var body: some View {
        HStack(spacing: 7) {
            Text(text)
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(color)
        }
        .accessibilityLabel(text)
    }
}

struct StudioPanel<Content: View>: View {
    var padding: CGFloat = 16
    var radius: CGFloat = 22
    @ViewBuilder var content: Content

    init(padding: CGFloat = 16, radius: CGFloat = 22,
         @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.radius = radius
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Theme.fill)
            }
    }
}

struct StudioPill: View {
    var title: String
    var symbol: String? = nil
    var tint: Color = Theme.accent

    var body: some View {
        HStack(spacing: 6) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 10, weight: .bold))
            }
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .lineLimit(1)
        }
        .foregroundColor(tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(tint.opacity(0.11), in: Capsule())
        .overlay(Capsule().strokeBorder(tint.opacity(0.2), lineWidth: 0.7))
    }
}

struct StudioActionButton: View {
    var title: String
    var symbol: String = "arrow.down.to.line"
    var busy: Bool = false
    var enabled: Bool = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if busy {
                    ProgressView().tint(.white).frame(width: 19, height: 19)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 17, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 13, weight: .bold))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 17)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(
                Theme.accent,
                in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .disabled(!enabled || busy)
        .opacity(enabled && !busy ? 1 : 0.54)
    }
}
