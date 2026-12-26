import SwiftUI
import UIKit

/// Link-to-preview screen. The preview
/// remains the decision point before anything is downloaded.
struct DownloadView: View {
    @ObservedObject private var state = AppState.shared
    @State private var field = ""
    @State private var busy = false
    @State private var clipboardLink: String?
    @State private var preview: PreviewRequest?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            StudioBackdrop()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        StudioMark()
                        Spacer()
                    }
                    .padding(.bottom, 30)

                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text("Download")
                            .foregroundColor(Theme.text)
                    }
                    .font(.system(size: 43, weight: .bold))
                    .lineSpacing(-3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)

                    Text("Paste an Instagram link to preview and save it.")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(Theme.sub)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 12)
                        .padding(.bottom, 24)

                    StudioPanel(padding: 16, radius: 24) {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(spacing: 10) {
                                Image(systemName: "link")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(Theme.accent)
                                    .frame(width: 38, height: 42)
                                    .background(Theme.accent.opacity(0.09),
                                                in: RoundedRectangle(cornerRadius: 12))
                                TextField("Paste a link or @username", text: $field)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundColor(Theme.text)
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                                    .keyboardType(.URL)
                                    .submitLabel(.go)
                                    .onSubmit { get() }
                                Button { paste() } label: {
                                    Image(systemName: "doc.on.clipboard")
                                        .font(.system(size: 16, weight: .semibold))
                                        .foregroundColor(Theme.text)
                                        .frame(width: 42, height: 42)
                                        .background(Theme.surface2.opacity(0.7),
                                                    in: RoundedRectangle(cornerRadius: 12))
                                }
                                .buttonStyle(PressStyle())
                                .accessibilityLabel("Paste from clipboard")
                            }
                            .padding(7)
                            .background(Theme.bg.opacity(0.56),
                                        in: RoundedRectangle(cornerRadius: 17, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous)
                                .strokeBorder(Theme.text.opacity(0.08), lineWidth: 0.8))

                            StudioActionButton(title: busy ? "Loading" : "Preview",
                                               symbol: "arrow.down.to.line",
                                               busy: busy) {
                                get()
                            }
                        }
                    }

                    if let clipboardLink {
                        Button {
                            field = clipboardLink
                            self.clipboardLink = nil
                            get()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "arrow.turn.down.right")
                                    .foregroundColor(Theme.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Copied link")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundColor(Theme.accent)
                                    Text("Open the copied Instagram link")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(Theme.text)
                                }
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .foregroundColor(Theme.sub)
                            }
                            .padding(14)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 17))
                            .overlay(RoundedRectangle(cornerRadius: 17)
                                .strokeBorder(Theme.accent.opacity(0.2), lineWidth: 0.8))
                        }
                        .buttonStyle(PressStyle())
                        .padding(.top, 12)
                    }



                    LiveTransfersPanel()
                }
                .padding(.horizontal, Theme.margin)
                .padding(.top, 22)
                .padding(.bottom, Theme.dockInset + 28)
            }
        }
        .onAppear { checkClipboard() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { checkClipboard() }
        }
        .fullScreenCover(item: $preview) { request in
            PreviewView(request: request).id(request.id)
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
                // URL form is only a hint. A clip shared as /p/
                // still lands in Reels because collectMedia
                // reads product_type; a /reel/ link resolved by
                // a metadata-less surface keeps the hint.
                let hint: MediaCategory = isReelUrl(text) ? .reels : .posts
                if let result = try? await engine.resolvePost(
                    link.value, expectVideo: hint == .reels, hint: hint) {
                    resolved = result.items
                }
                if resolved.isEmpty && !engine.router.rateLimited {
                    engine.router.resetAnonymous()
                    if let retry = try? await engine.resolvePost(
                        link.value, expectVideo: hint == .reels, hint: hint) {
                        resolved = retry.items
                    }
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
                ToastCenter.shared.show(engine.router.rateLimited
                    ? "Instagram is limiting requests. Try again in a few minutes."
                    : "Could not load this link. Please try again.")
                return
            }
            // A reel proved by metadata also fixes any older
            // copy sitting in Posts.
            let reelCodes = Set(resolved.filter { $0.category == .reels }
                .map { $0.shortcode }.filter { !$0.isEmpty })
            if !reelCodes.isEmpty {
                let user = resolved.first?.username ?? ""
                Task.detached(priority: .utility) {
                    reclassifyExisting(shortcodes: reelCodes, to: .reels,
                                       username: user)
                }
            }
            ImageLoader.shared.prefetch(
                resolved.map { $0.thumbUrl }, maxPixel: 500)
            hapticSuccess()
            preview = PreviewRequest(
                shortcode: link.kind == .post ? link.value : "",
                title: resolved.first?.username.isEmpty == false
                    ? "@\(resolved.first!.username)" : "",
                posterUrl: resolved.first?.thumbUrl ?? "",
                items: resolved,
                category: resolved.first?.category ?? .posts)
        }
    }
}

/// Isolated observer: progress ticks re-render only this panel,
/// never the whole Studio page (glass, metrics, intake).
private struct LiveTransfersPanel: View {
    @ObservedObject private var downloads = DownloadManager.shared
    var body: some View {
        Group {
            let active = downloads.jobs.filter { $0.isActive }
            if !active.isEmpty {
                StudioPanel(padding: 16) {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack {
                            StudioEyebrow(text: "Downloading", color: Theme.red)
                            Spacer()
                            StudioPill(title: "\(active.count) ACTIVE",
                                       symbol: "arrow.down.circle.fill",
                                       tint: Theme.red)
                        }
                        ForEach(active) { job in
                            VStack(alignment: .leading, spacing: 7) {
                                HStack(spacing: 10) {
                                    Image(systemName: "arrow.down.doc")
                                        .foregroundColor(Theme.accent)
                                    Text(job.title)
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(Theme.text)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(job.progress >= 0
                                         ? "\(Int((job.progress * 100).rounded()))%" : "…")
                                        .font(.system(size: 12, weight: .bold))
                                        .monospacedDigit()
                                        .foregroundColor(Theme.accent)
                                }
                                ThinProgress(value: job.progress)
                            }
                        }
                    }
                }
                .padding(.bottom, 12)
            }
        }
    }
}
