import SwiftUI
import UIKit

/// Download tab: paste a link, preview grid with selection,
/// download. No reports, no recent list, no technical words.
struct DownloadView: View {
    @ObservedObject private var state = AppState.shared
    @ObservedObject private var downloads = DownloadManager.shared
    @State private var field = ""
    @State private var busy = false
    @State private var items: [MediaItem] = []
    @State private var selected: Set<String> = []
    @State private var clipboardLink: String?
    @State private var preview: PreviewRequest?
    @Environment(\.scenePhase) private var scenePhase

    private var selectedItems: [MediaItem] {
        items.filter { selected.contains($0.id) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("IGDL")
                    .font(.system(size: 34, weight: .bold))
                    .foregroundColor(Theme.text)
                Spacer().frame(height: 24)

                HStack(spacing: 8) {
                    TextField("Paste a link or @username", text: $field)
                        .foregroundColor(Theme.text)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.go)
                        .onSubmit { get() }
                    Button("Paste") { paste() }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.text)
                        .padding(.horizontal, 16)
                        .frame(height: 40)
                        .background(Theme.surface2)
                        .clipShape(RoundedRectangle(cornerRadius: 12,
                                                    style: .continuous))
                        .buttonStyle(PressStyle())
                }
                .padding(.leading, 16)
                .padding(.trailing, 6)
                .padding(.vertical, 6)
                .background(Theme.fill)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

                if let clipboardLink {
                    Spacer().frame(height: 10)
                    Button {
                        field = clipboardLink
                        self.clipboardLink = nil
                        get()
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "link")
                                .foregroundColor(Theme.red)
                            Text("Open the link you copied")
                                .foregroundColor(Theme.text)
                                .font(.system(size: 15))
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(Theme.sub)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 13)
                        .background(Theme.fill)
                        .clipShape(RoundedRectangle(cornerRadius: 18,
                                                    style: .continuous))
                    }
                    .buttonStyle(PressStyle())
                }

                Spacer().frame(height: 14)
                RedButton(label: busy ? "Loading…" : "Get",
                          icon: "arrow.down.circle.fill", busy: busy) {
                    get()
                }

                if !items.isEmpty {
                    Spacer().frame(height: 22)
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 3),
                                       count: 3),
                        spacing: 3
                    ) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { pair in
                            gridCell(pair.element, index: pair.offset)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    Spacer().frame(height: 14)
                    RedButton(
                        label: "Download \(selectedItems.count) item\(selectedItems.count == 1 ? "" : "s")",
                        icon: "arrow.down.circle.fill",
                        enabled: !selectedItems.isEmpty && !downloads.busy
                    ) {
                        downloadSelected()
                    }
                }

                let active = downloads.jobs.filter { $0.isActive }
                if !active.isEmpty {
                    Spacer().frame(height: 26)
                    Text("Downloading")
                        .font(.system(size: 19, weight: .bold))
                        .foregroundColor(Theme.text)
                    Spacer().frame(height: 10)
                    ForEach(active) { job in
                        HStack {
                            Text(job.title)
                                .foregroundColor(Theme.text)
                                .lineLimit(1)
                            Spacer()
                            Text(job.progress >= 0
                                 ? "\(Int(job.progress * 100))%" : "…")
                                .foregroundColor(Theme.sub)
                                .font(.system(size: 13))
                        }
                        ProgressView(value: max(job.progress, 0))
                            .tint(Theme.red)
                            .padding(.bottom, 12)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, Theme.dockInset)
        }
        .background(Theme.bg)
        .onAppear { checkClipboard() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { checkClipboard() }
        }
        .fullScreenCover(item: $preview) { request in
            PreviewView(request: request)
        }
    }

    private func gridCell(_ item: MediaItem, index: Int) -> some View {
        let isSelected = selected.contains(item.id)
        return ZStack(alignment: .topTrailing) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    RemoteImage(candidates: [item.thumbUrl,
                                             item.isVideo ? "" : item.url]
                        .filter { !$0.isEmpty }, maxPixel: 500)
                }
                .clipped()
            if item.isVideo {
                VStack {
                    Spacer()
                    HStack {
                        Image(systemName: "play.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.white)
                            .shadow(color: .black.opacity(0.6), radius: 4)
                        Spacer()
                    }
                }
                .padding(8)
            }
            Button {
                if isSelected { selected.remove(item.id) }
                else { selected.insert(item.id) }
            } label: {
                Image(systemName: isSelected
                      ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24))
                    .foregroundColor(isSelected ? Theme.red : .white.opacity(0.85))
                    .shadow(color: .black.opacity(0.5), radius: 3)
                    .padding(6)
            }
            .buttonStyle(.plain)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            preview = PreviewRequest(
                title: items.first?.username.isEmpty == false
                    ? "@\(items.first!.username)" : "",
                posterUrl: item.thumbUrl,
                items: items,
                startIndex: index)
        }
    }

    private func checkClipboard() {
        guard let text = UIPasteboard.general.string?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            text.contains("instagram.com"), text != field
        else {
            clipboardLink = nil
            return
        }
        clipboardLink = text
    }

    private func paste() {
        guard let text = UIPasteboard.general.string?
            .trimmingCharacters(in: .whitespacesAndNewlines),
            !text.isEmpty
        else {
            ToastCenter.shared.show("Clipboard is empty")
            return
        }
        field = text
        clipboardLink = nil
    }

    private func get() {
        let text = field.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        let link = classifyLink(text)
        switch link.kind {
        case .profile:
            state.openProfile(link.value)
            return
        case .unknown:
            ToastCenter.shared.show("Paste an Instagram link")
            return
        case .post, .story, .highlight:
            break
        }
        busy = true
        Task {
            let engine = state.engine
            var resolved: [MediaItem] = []
            switch link.kind {
            case .post:
                let category: MediaCategory = isReelUrl(text) ? .reels : .posts
                if let result = try? await engine.resolvePost(
                    link.value, expectVideo: category == .reels) {
                    resolved = result.items.map { $0.with(category: category) }
                }
            case .story:
                resolved = await engine.stories(link.value)
            case .highlight:
                resolved = await engine.highlight(link.value)
            case .profile, .unknown:
                break
            }
            busy = false
            if resolved.isEmpty {
                ToastCenter.shared.show("Could not get this. It may be private.")
                return
            }
            items = resolved
            selected = Set(resolved.map { $0.id })
            ImageLoader.shared.prefetch(
                resolved.map { $0.thumbUrl }, maxPixel: 500)
            hapticSuccess()
        }
    }

    private func downloadSelected() {
        let selection = selectedItems
        guard !selection.isEmpty else { return }
        Task {
            let jobs = await downloads.downloadAll(selection) { item, i in
                let base = !item.shortcode.isEmpty
                    ? item.shortcode
                    : (!item.username.isEmpty ? item.username : "igdl")
                return selection.count > 1 ? "\(base)_\(i + 1)" : base
            }
            let saved = jobs.filter { $0.savedVerified }.count
            if saved == jobs.count && saved > 0 {
                ToastCenter.shared.show("Saved to Library")
                hapticSuccess()
            } else if saved > 0 {
                ToastCenter.shared.show("Saved \(saved) of \(jobs.count)")
            } else {
                ToastCenter.shared.show("Could not save. Try again.")
            }
        }
    }
}
