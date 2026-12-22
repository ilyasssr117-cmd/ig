import SwiftUI

/// Original IGDL design: matte black, signal red, layered dark
/// surfaces, Liquid Glass only on the control layer (dock, bars,
/// toast, over-media buttons).
enum Theme {
    static let red = Color(red: 1.0, green: 0x1E / 255, blue: 0x3C / 255)
    static let redDark = Color(red: 0xD9 / 255, green: 0x04 / 255, blue: 0x29 / 255)
    static let bg = Color(red: 0x0B / 255, green: 0x0B / 255, blue: 0x0D / 255)
    static let surface = Color(red: 0x1A / 255, green: 0x1A / 255, blue: 0x1E / 255)
    static let surface2 = Color(red: 0x2C / 255, green: 0x2C / 255, blue: 0x2E / 255)
    static let fill = Color(red: 0x1D / 255, green: 0x1D / 255, blue: 0x1F / 255)
    static let line = Color(red: 0x2E / 255, green: 0x2E / 255, blue: 0x33 / 255)
    static let text = Color.white
    static let sub = Color(red: 0x98 / 255, green: 0x98 / 255, blue: 0x9F / 255)

    static let dockHeight: CGFloat = 58
    static let dockInset: CGFloat = 96
}

struct RedButton: View {
    var label: String
    var icon: String? = nil
    var busy: Bool = false
    var enabled: Bool = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if busy {
                    ProgressView().tint(.white)
                } else if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .semibold))
                }
                Text(label)
                    .font(.system(size: 16, weight: .semibold))
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(enabled && !busy ? Theme.redDark : Theme.surface2)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .disabled(!enabled || busy)
    }
}

struct SoftButton: View {
    var label: String
    var icon: String? = nil
    var danger: Bool = false
    var enabled: Bool = true
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .semibold))
                }
                Text(label)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundColor(danger ? Theme.red : Theme.text)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .padding(.horizontal, 8)
            .background(Theme.fill)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(PressStyle())
        .disabled(!enabled)
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Segmented control, red selected — same as the original.
struct Segments<T: Hashable>: View {
    var values: [T]
    @Binding var selected: T
    var labelOf: (T) -> String
    var onSelect: ((T) -> Void)? = nil

    @Namespace private var ns

    var body: some View {
        HStack(spacing: 0) {
            ForEach(values, id: \.self) { value in
                let active = value == selected
                Button {
                    withAnimation(.easeOut(duration: 0.22)) { selected = value }
                    onSelect?(value)
                } label: {
                    Text(labelOf(value))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(active ? .white : Theme.sub)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .background {
                            if active {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(Theme.redDark)
                                    .matchedGeometryEffect(id: "seg", in: ns)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Theme.fill)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct SectionTitle: View {
    var text: String
    var body: some View {
        Text(text)
            .font(.system(size: 22, weight: .bold))
            .foregroundColor(Theme.text)
    }
}

/// Short human toast. No technical words, ever.
@MainActor
final class ToastCenter: ObservableObject {
    static let shared = ToastCenter()
    @Published var message: String?
    private var task: Task<Void, Never>?

    func show(_ text: String) {
        message = text
        task?.cancel()
        task = Task {
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if !Task.isCancelled { message = nil }
        }
    }
}

struct ToastView: View {
    @ObservedObject var center = ToastCenter.shared

    var body: some View {
        VStack {
            Spacer()
            if let message = center.message {
                Text(message)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Theme.text)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.14)))
                    .padding(.bottom, Theme.dockInset + 8)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.22), value: center.message)
        .allowsHitTesting(false)
    }
}

func hapticSuccess() {
    UINotificationFeedbackGenerator().notificationOccurred(.success)
}
