import AVKit
import SwiftUI

/// What a preview needs. Opens instantly with the poster; media
/// either arrives already resolved (direct grid items) or is
/// resolved in the background while the poster is on screen.
struct PreviewRequest: Identifiable {
    let id = UUID()
    /// Identity of the tapped post. A new tap is a new request, so
    /// a preview can never show the previous post.
    var shortcode: String = ""
    var title: String = ""
    var posterUrl: String = ""
    var items: [MediaItem] = []
    var startIndex: Int = 0
    /// Background resolve when items are not known yet.
    var resolve: (() async -> [MediaItem])? = nil
}

struct PreviewView: View {
    var request: PreviewRequest
    @Environment(\.dismiss) private var dismiss
    @State private var items: [MediaItem] = []
    @State private var index: Int = 0
    @State private var loading = false
    @State private var downloading = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if items.isEmpty {
                // Instant poster while resolving — never a blank wait.
                RemoteImage(request.posterUrl, maxPixel: 1200,
                            contentMode: .fit)
                    .ignoresSafeArea()
                if loading {
                    ProgressView().tint(.white).scaleEffect(1.3)
                }
            } else {
                TabView(selection: $index) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { pair in
                        MediaPage(item: pair.element)
                            .tag(pair.offset)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .ignoresSafeArea()
            }

            VStack {
                HStack(spacing: 10) {
                    RoundButton(icon: "chevron.left") { dismiss() }
                    Text(request.title)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Spacer()
                    if items.count > 1 {
                        Text("\(index + 1)/\(items.count)")
                            .foregroundColor(.white.opacity(0.7))
                            .font(.system(size: 14, weight: .semibold))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
                Spacer()
                if !items.isEmpty {
                    VStack(spacing: 8) {
                        RedButton(
                            label: downloading ? "Downloading…" : "Download",
                            icon: "arrow.down.circle.fill",
                            busy: downloading
                        ) {
                            download([items[min(index, items.count - 1)]])
                        }
                        if items.count > 1 {
                            SoftButton(label: "Download all (\(items.count))",
                                       enabled: !downloading) {
                                download(items)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 18)
                }
            }
        }
        .task(id: request.id) {
            items = request.items
            index = min(request.startIndex, max(0, items.count - 1))
            if items.isEmpty, !request.shortcode.isEmpty,
               let cached = ResolvedCache.shared.get(request.shortcode) {
                items = cached
            }
            if items.isEmpty, let resolve = request.resolve {
                loading = true
                let resolved = await resolve()
                // Stale-result guard: only the still-visible
                // preview for this exact post may take the result.
                guard !Task.isCancelled else { return }
                loading = false
                if !request.shortcode.isEmpty && !resolved.isEmpty {
                    ResolvedCache.shared.set(request.shortcode, resolved)
                }
                items = resolved
                if items.isEmpty {
                    ToastCenter.shared.show("Could not open this.")
                    dismiss()
                }
            } else if !request.shortcode.isEmpty && !items.isEmpty {
                ResolvedCache.shared.set(request.shortcode, items)
            }
        }
    }

    private func download(_ selection: [MediaItem]) {
        guard !downloading, !selection.isEmpty else { return }
        downloading = true
        Task {
            let jobs = await DownloadManager.shared.downloadAll(selection) { item, i in
                let base = !item.shortcode.isEmpty
                    ? item.shortcode
                    : (!item.username.isEmpty ? item.username : "igdl")
                return selection.count > 1 ? "\(base)_\(i + 1)" : base
            }
            downloading = false
            // "Saved" only for files verified on disk.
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

private struct RoundButton: View {
    var icon: String
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 38, height: 38)
                .background(Color.black.opacity(0.4), in: Circle())
        }
        .buttonStyle(PressStyle())
    }
}

private struct MediaPage: View {
    var item: MediaItem

    var body: some View {
        if item.isVideo {
            VideoPage(urlString: item.url, posterUrl: item.thumbUrl)
        } else {
            ZoomableImage(candidates: [item.url, item.thumbUrl]
                .filter { !$0.isEmpty })
        }
    }
}

private struct ZoomableImage: View {
    var candidates: [String]
    @State private var image: UIImage?
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        ZStack {
            // Poster/thumbnail first, full image swaps in.
            RemoteImage(candidates: Array(candidates.reversed()),
                        maxPixel: 800, contentMode: .fit)
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                scale = min(max(lastScale * value, 1), 4)
                            }
                            .onEnded { _ in
                                lastScale = scale
                                if scale <= 1 { offset = .zero; lastOffset = .zero }
                            })
                    .simultaneousGesture(
                        DragGesture()
                            .onChanged { value in
                                guard scale > 1 else { return }
                                offset = CGSize(
                                    width: lastOffset.width + value.translation.width,
                                    height: lastOffset.height + value.translation.height)
                            }
                            .onEnded { _ in lastOffset = offset })
                    .onTapGesture(count: 2) {
                        withAnimation(.easeOut(duration: 0.2)) {
                            scale = scale > 1 ? 1 : 2
                            lastScale = scale
                            if scale == 1 { offset = .zero; lastOffset = .zero }
                        }
                    }
            }
        }
        .task(id: candidates.joined(separator: "|")) {
            image = await ImageLoader.shared.load(candidates, maxPixel: 2048)
        }
    }
}

private struct VideoPage: View {
    var urlString: String
    var posterUrl: String
    @State private var player: AVPlayer?
    @State private var ready = false

    var body: some View {
        ZStack {
            if !posterUrl.isEmpty {
                RemoteImage(posterUrl, maxPixel: 1200, contentMode: .fit)
            }
            if let player {
                VideoPlayer(player: player)
                    .opacity(ready ? 1 : 0)
            }
            if !ready {
                ProgressView().tint(.white)
            }
        }
        .task(id: urlString) {
            guard let url = URL(string: urlString) else { return }
            let asset = AVURLAsset(url: url, options: [
                "AVURLAssetHTTPHeaderFieldsKey": ImageLoader.cdnHeaders,
            ])
            let item = AVPlayerItem(asset: asset)
            let newPlayer = AVPlayer(playerItem: item)
            newPlayer.isMuted = false
            player = newPlayer
            // Poster stays until the first frame can play.
            for _ in 0..<100 {
                if item.status == .readyToPlay { break }
                if item.status == .failed { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            ready = item.status == .readyToPlay
            if ready { newPlayer.play() }
        }
        .onDisappear {
            // Tear the player down so players never leak or stack.
            player?.pause()
            player?.replaceCurrentItem(with: nil)
            player = nil
            ready = false
        }
    }
}

/// Resolved media per post, so reopening a preview is instant.
final class ResolvedCache {
    static let shared = ResolvedCache()
    private var store: [String: [MediaItem]] = [:]
    private let lock = NSLock()

    func get(_ shortcode: String) -> [MediaItem]? {
        lock.lock(); defer { lock.unlock() }
        return store[shortcode]
    }

    func set(_ shortcode: String, _ items: [MediaItem]) {
        lock.lock(); defer { lock.unlock() }
        if store.count > 200 { store.removeAll() }
        store[shortcode] = items
    }
}

// MARK: - Local library preview

struct LocalPreviewView: View {
    var file: LibraryFile
    @Environment(\.dismiss) private var dismiss
    @State private var showShare = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if file.isVideo {
                LocalVideoPage(url: file.url)
                    .ignoresSafeArea()
            } else if let image = UIImage(contentsOfFile: file.url.path) {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
            }
            VStack {
                HStack(spacing: 10) {
                    RoundButton(icon: "chevron.left") { dismiss() }
                    Text(file.username.isEmpty ? "" : "@\(file.username)")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Spacer()
                    RoundButton(icon: "square.and.arrow.up") { showShare = true }
                    RoundButton(icon: "photo.on.rectangle") { saveToPhotos() }
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
                Spacer()
            }
        }
        .sheet(isPresented: $showShare) {
            ShareSheet(items: [file.url])
        }
    }

    private func saveToPhotos() {
        Task {
            let ok = await DownloadManager.saveToPhotos(
                file.url, isVideo: file.isVideo)
            ToastCenter.shared.show(ok ? "Saved to Photos" : "Could not save.")
        }
    }
}

private struct LocalVideoPage: View {
    var url: URL
    @State private var player: AVPlayer?

    var body: some View {
        Group {
            if let player {
                VideoPlayer(player: player)
            } else {
                Color.black
            }
        }
        .task(id: url) {
            let newPlayer = AVPlayer(url: url)
            player = newPlayer
            newPlayer.play()
        }
        .onDisappear {
            player?.pause()
            player?.replaceCurrentItem(with: nil)
            player = nil
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController,
                                context: Context) {}
}
