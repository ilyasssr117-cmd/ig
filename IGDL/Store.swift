import Combine
import Foundation

/// Persistent state: settings, bulk done-state, library scanning,
/// and the shared downloads-changed signal.
///
/// Library freshness is structural, not remembered: every completed
/// download bumps `downloadsVersion`, Library observes it and also
/// reloads on every appear. A stale list cannot survive either.
final class Store: ObservableObject {
    static let shared = Store()

    @Published var saveToPhotos: Bool {
        didSet { defaults.set(saveToPhotos, forKey: "saveToPhotos") }
    }
    @Published var dark: Bool {
        didSet { defaults.set(dark, forKey: "dark") }
    }
    @Published var glass: Bool {
        didSet { defaults.set(glass, forKey: "glass") }
    }
    /// Bumped after every completed (and verified) download/delete.
    @Published private(set) var downloadsVersion: Int = 0

    private let defaults = UserDefaults.standard
    private var done: [String: Set<String>] = [:]

    private init() {
        // Downloads stay in the app unless the user turns this on.
        saveToPhotos = defaults.bool(forKey: "saveToPhotos")
        dark = defaults.object(forKey: "dark") as? Bool ?? true
        glass = defaults.object(forKey: "glass") as? Bool ?? true
        if let data = defaults.data(forKey: "bulkDone"),
           let decoded = try? JSONDecoder().decode(
               [String: [String]].self, from: data) {
            done = decoded.mapValues { Set($0) }
        }
    }

    func downloadsChanged() {
        if Thread.isMainThread {
            downloadsVersion += 1
        } else {
            DispatchQueue.main.async { self.downloadsVersion += 1 }
        }
    }

    // MARK: - Bulk resume state

    func isDone(_ username: String, _ shortcode: String) -> Bool {
        done[username.lowercased()]?.contains(shortcode) ?? false
    }

    func markDone(_ username: String, _ shortcode: String) {
        done[username.lowercased(), default: []].insert(shortcode)
        if let data = try? JSONEncoder().encode(
            done.mapValues { Array($0) }) {
            defaults.set(data, forKey: "bulkDone")
        }
    }
}

// MARK: - Library on disk

/// Documents/IGDL/<category>/<username>/...
func libraryRoot() -> URL {
    let docs = FileManager.default.urls(
        for: .documentDirectory, in: .userDomainMask)[0]
    let root = docs.appendingPathComponent("IGDL", isDirectory: true)
    try? FileManager.default.createDirectory(
        at: root, withIntermediateDirectories: true)
    return root
}

struct LibraryFile: Identifiable {
    var url: URL
    var modified: Date
    var size: Int
    var category: MediaCategory
    var username: String

    var id: String { url.path }
    var name: String { url.lastPathComponent }
    var isVideo: Bool {
        let lower = name.lowercased()
        return lower.hasSuffix(".mp4") || lower.hasSuffix(".mov")
    }
}

private let mediaExtensions: Set<String> = [
    "jpg", "jpeg", "png", "webp", "mp4", "mov",
]

/// Recursive scan of the whole library. Category comes from the
/// first folder under IGDL/; legacy flat username folders (from
/// the Flutter version) count as Posts so old downloads still show.
func scanLibrary() -> [LibraryFile] {
    let root = libraryRoot()
    let fm = FileManager.default
    guard let enumerator = fm.enumerator(
        at: root,
        includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
        options: [.skipsHiddenFiles])
    else { return [] }

    var files: [LibraryFile] = []
    for case let url as URL in enumerator {
        let ext = url.pathExtension.lowercased()
        if ext == "part" || !mediaExtensions.contains(ext) { continue }
        let values = try? url.resourceValues(
            forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = values?.fileSize ?? 0
        if size == 0 { continue }

        let relative = url.path.replacingOccurrences(
            of: root.path + "/", with: "")
        let parts = relative.split(separator: "/").map(String.init)
        var category = MediaCategory.posts
        var username = ""
        if let first = parts.first,
           let parsed = MediaCategory(rawValue: first) {
            category = parsed
            if parts.count > 2 { username = parts[1] }
        } else if parts.count > 1 {
            username = parts[0]
        }
        files.append(LibraryFile(
            url: url,
            modified: values?.contentModificationDate ?? .distantPast,
            size: size,
            category: category,
            username: username))
    }
    files.sort { $0.modified > $1.modified }
    return files
}

/// A download only counts as saved when the final file exists on
/// disk with size > 0. Checked before any "Saved" is shown.
func verifiedOnDisk(_ url: URL) -> Bool {
    let values = try? url.resourceValues(forKeys: [.fileSizeKey])
    return (values?.fileSize ?? 0) > 0
}
