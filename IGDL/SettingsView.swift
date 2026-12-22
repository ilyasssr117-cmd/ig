import SwiftUI

/// Settings, kept short: Photos saving (off by default), look,
/// storage. Nothing else.
struct SettingsView: View {
    @ObservedObject private var store = Store.shared
    @State private var files: [LibraryFile] = []
    @State private var confirmDelete = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Settings")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundColor(Theme.text)
                Spacer().frame(height: 22)

                card {
                    toggleRow(icon: "photo.on.rectangle",
                              label: "Also save to Photos",
                              value: $store.saveToPhotos, divider: false)
                }
                Spacer().frame(height: 14)
                card {
                    toggleRow(icon: "moon.fill", label: "Dark",
                              value: $store.dark)
                    toggleRow(icon: "sparkles", label: "Glass",
                              value: $store.glass, divider: false)
                }
                Spacer().frame(height: 14)
                card {
                    row(icon: "folder.fill", label: "Downloads",
                        detail: "\(files.count) · \(fmtBytes(files.reduce(0) { $0 + $1.size }))")
                    Button {
                        confirmDelete = true
                    } label: {
                        row(icon: "trash.fill", label: "Delete all",
                            danger: true, divider: false)
                    }
                    .buttonStyle(.plain)
                    .disabled(files.isEmpty)
                    .opacity(files.isEmpty ? 0.45 : 1)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, Theme.dockInset)
        }
        .background(Theme.bg)
        .onAppear { files = scanLibrary() }
        .onChange(of: store.downloadsVersion) { _ in
            files = scanLibrary()
        }
        .alert("Delete all downloads?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { deleteAll() }
        }
    }

    private func card<Content: View>(
        @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) { content() }
            .background(Theme.surface)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func toggleRow(icon: String, label: String,
                           value: Binding<Bool>,
                           divider: Bool = true) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                iconBox(icon)
                Text(label)
                    .font(.system(size: 16))
                    .foregroundColor(Theme.text)
                Spacer()
                Toggle("", isOn: value)
                    .labelsHidden()
                    .tint(Theme.redDark)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            if divider {
                Divider().background(Theme.line).padding(.leading, 58)
            }
        }
    }

    private func row(icon: String, label: String, detail: String = "",
                     danger: Bool = false, divider: Bool = true) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                iconBox(icon, danger: danger)
                Text(label)
                    .font(.system(size: 16))
                    .foregroundColor(danger ? Theme.red : Theme.text)
                Spacer()
                if !detail.isEmpty {
                    Text(detail)
                        .foregroundColor(Theme.sub)
                        .font(.system(size: 15))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            if divider {
                Divider().background(Theme.line).padding(.leading, 58)
            }
        }
        .contentShape(Rectangle())
    }

    private func iconBox(_ icon: String, danger: Bool = false) -> some View {
        Image(systemName: icon)
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(danger ? Theme.red : Theme.text)
            .frame(width: 32, height: 32)
            .background(Theme.fill)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func deleteAll() {
        let root = libraryRoot()
        if let entries = try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil) {
            for entry in entries {
                try? FileManager.default.removeItem(at: entry)
            }
        }
        Store.shared.downloadsChanged()
        files = scanLibrary()
        ToastCenter.shared.show("Deleted")
    }
}
