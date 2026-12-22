import ImageIO
import AVFoundation
import SwiftUI
import UIKit

/// Library: everything downloaded. Filter is only
/// Posts / Reels / Stories. Reloads on every appear and whenever
/// a download completes — the list can never be stale.
struct LibraryView: View {
    var isActive: Bool
    @ObservedObject private var store = Store.shared
    @State private var files: [LibraryFile] = []
    @State private var filter: MediaCategory = .posts
    @State private var selecting = false
    @State private var selected: Set<String> = []
    @State private var preview: LibraryFile?
    @State private var showShare = false
    @State private var confirmDelete = false

    private var visible: [LibraryFile] {
        files.filter { $0.category == filter }
    }
    private var selectedFiles: [LibraryFile] {
        files.filter { selected.contains($0.id) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Downloads")
                            .font(.system(size: 34, weight: .bold))
                            .foregroundColor(Theme.text)
                        Text("\(files.count) · \(fmtBytes(files.reduce(0) { $0 + $1.size }))")
                            .foregroundColor(Theme.sub)
                            .font(.system(size: 15))
                    }
                    Spacer()
                    if !files.isEmpty {
                        Button(selecting ? "Done" : "Select") {
                            selecting.toggle()
                            selected.removeAll()
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Theme.red)
                    }
                }
                Spacer().frame(height: 16)
                Segments(values: MediaCategory.allCases, selected: $filter,
                         labelOf: { $0.label })

                if selecting && !selected.isEmpty {
                    Spacer().frame(height: 14)
                    HStack(spacing: 18) {
                        Text("\(selected.count) selected")
                            .foregroundColor(Theme.text)
                            .font(.system(size: 15, weight: .semibold))
                        Spacer()
                        iconButton("square.and.arrow.up") { showShare = true }
                        iconButton("photo.on.rectangle") { saveSelected() }
                        iconButton("trash", danger: true) { confirmDelete = true }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial,
                                in: RoundedRectangle(cornerRadius: 18,
                                                     style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18,
                                              style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12)))
                }

                Spacer().frame(height: 16)
                if visible.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "tray")
                            .font(.system(size: 40))
                            .foregroundColor(Theme.sub)
                        Text("Nothing here yet")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(Theme.text)
                        Text("Your downloads will show here.")
                            .foregroundColor(Theme.sub)
                            .font(.system(size: 15))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 60)
                } else {
                    LazyVGrid(
                        columns: Array(
                            repeating: GridItem(.flexible(), spacing: 8), count: 3),
                        spacing: 8
                    ) {
                        ForEach(visible) { file in
                            cell(file)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, Theme.dockInset)
        }
        .background(Theme.bg)
        .refreshable { reload() }
        .onAppear { reload() }
        .onChange(of: isActive) { active in
            if active { reload() }
        }
        .onChange(of: store.downloadsVersion) { _ in reload() }
        .fullScreenCover(item: $preview) { file in
            LocalPreviewView(file: file)
        }
        .sheet(isPresented: $showShare) {
            ShareSheet(items: selectedFiles.map { $0.url })
        }
        .alert("Delete \(selected.count)?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { deleteSelected() }
        }
    }

    private func iconButton(_ name: String, danger: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(danger ? Theme.red : Theme.text)
        }
        .buttonStyle(PressStyle())
    }

    private func cell(_ file: LibraryFile) -> some View {
        let isSelected = selected.contains(file.id)
        return ZStack(alignment: .topTrailing) {
            Color.clear
                .aspectRatio(0.8, contentMode: .fit)
                .overlay { LocalThumb(file: file) }
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            if file.isVideo {
                VStack {
                    Spacer()
                    HStack {
                        Image(systemName: "play.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.white)
                            .shadow(color: .black.opacity(0.6), radius: 4)
                        Spacer()
                    }
                }
                .padding(8)
            }
            if selecting {
                Image(systemName: isSelected
                      ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24))
                    .foregroundColor(isSelected ? Theme.red : .white.opacity(0.85))
                    .shadow(color: .black.opacity(0.5), radius: 3)
                    .padding(6)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if selecting {
                if isSelected { selected.remove(file.id) }
                else { selected.insert(file.id) }
            } else {
                preview = file
            }
        }
        .onLongPressGesture {
            selecting = true
            selected.insert(file.id)
        }
    }

    private func reload() {
        files = scanLibrary()
    }

    private func saveSelected() {
        let chosen = selectedFiles
        Task {
            var ok = 0
            for file in chosen {
                if await DownloadManager.saveToPhotos(
                    file.url, isVideo: file.isVideo) {
                    ok += 1
                }
            }
            ToastCenter.shared.show(
                ok == chosen.count ? "Saved to Photos"
                    : "Saved \(ok) of \(chosen.count)")
        }
    }

    private func deleteSelected() {
        for file in selectedFiles {
            try? FileManager.default.removeItem(at: file.url)
        }
        selected.removeAll()
        selecting = false
        Store.shared.downloadsChanged()
        reload()
        ToastCenter.shared.show("Deleted")
    }
}

/// Local thumbnail: downsampled image, or a generated video frame.
private struct LocalThumb: View {
    var file: LibraryFile
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Theme.fill
                    Image(systemName: file.isVideo ? "play.rectangle" : "photo")
                        .foregroundColor(Theme.sub.opacity(0.6))
                }
            }
        }
        .task(id: file.id) {
            image = await Self.load(file)
        }
    }

    private static let cache = NSCache<NSString, UIImage>()

    private static func load(_ file: LibraryFile) async -> UIImage? {
        if let hit = cache.object(forKey: file.id as NSString) { return hit }
        let loaded: UIImage?
        if file.isVideo {
            let asset = AVURLAsset(url: file.url)
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 500, height: 500)
            if let cg = try? await generator.image(
                at: CMTime(seconds: 0.1, preferredTimescale: 600)).image {
                loaded = UIImage(cgImage: cg)
            } else {
                loaded = nil
            }
        } else if let data = try? Data(contentsOf: file.url),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(
                    source, 0,
                    [kCGImageSourceCreateThumbnailFromImageAlways: true,
                     kCGImageSourceThumbnailMaxPixelSize: 500,
                     kCGImageSourceCreateThumbnailWithTransform: true]
                        as CFDictionary) {
            loaded = UIImage(cgImage: cg)
        } else {
            loaded = nil
        }
        if let loaded {
            cache.setObject(loaded, forKey: file.id as NSString)
        }
        return loaded
    }
}
