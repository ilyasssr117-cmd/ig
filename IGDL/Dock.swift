import SwiftUI

enum IgdlTab: Int, CaseIterable {
    case download, profile, library, settings

    var label: String {
        switch self {
        case .download: return "Download"
        case .profile: return "Profile"
        case .library: return "Library"
        case .settings: return "Settings"
        }
    }

    var icon: String {
        switch self {
        case .download: return "arrow.down.circle.fill"
        case .profile: return "person.crop.circle.fill"
        case .library: return "tray.full.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

/// Floating Liquid Glass dock with a sliding indicator you can
/// also drag across, like the original.
struct Dock: View {
    @Binding var tab: IgdlTab
    var libraryBadge: Int = 0
    @Namespace private var ns
    @State private var dragIndex: Int?

    var body: some View {
        GeometryReader { geo in
            let count = CGFloat(IgdlTab.allCases.count)
            let slot = geo.size.width / count
            HStack(spacing: 0) {
                ForEach(IgdlTab.allCases, id: \.rawValue) { item in
                    let active = (dragIndex ?? tab.rawValue) == item.rawValue
                    VStack(spacing: 3) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: item.icon)
                                .font(.system(size: 21, weight: .semibold))
                            if item == .library && libraryBadge > 0 {
                                Text("\(libraryBadge)")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Theme.red, in: Capsule())
                                    .offset(x: 12, y: -6)
                            }
                        }
                        Text(item.label)
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundColor(active ? Theme.red : Theme.sub)
                    .frame(width: slot, height: Theme.dockHeight)
                    .background {
                        if active {
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .fill(Color.white.opacity(0.10))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.16)))
                                .padding(4)
                                .matchedGeometryEffect(id: "dock", in: ns)
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.85)) {
                            tab = item
                        }
                    }
                }
            }
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        let index = min(max(Int(value.location.x / slot), 0),
                                        IgdlTab.allCases.count - 1)
                        if dragIndex != index {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                                dragIndex = index
                            }
                        }
                    }
                    .onEnded { _ in
                        if let dragIndex, let target = IgdlTab(rawValue: dragIndex) {
                            tab = target
                        }
                        dragIndex = nil
                    })
        }
        .frame(height: Theme.dockHeight)
        .background(.ultraThinMaterial,
                    in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14)))
        .shadow(color: .black.opacity(0.45), radius: 24, y: 10)
    }
}
