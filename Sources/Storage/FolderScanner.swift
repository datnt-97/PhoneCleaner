import Foundation

func sizeString(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

struct FolderEntry: Identifiable, Hashable {
    let url: URL
    var id: URL { url }
    var name: String { url.lastPathComponent }
    let isDirectory: Bool
    var size: Int64?        // nil = đang tính
    var itemCount: Int?     // số file bên trong (với thư mục)
}

enum FS {
    static let keys: [URLResourceKey] = [
        .isDirectoryKey, .isSymbolicLinkKey,
        .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey,
    ]

    static func fileSize(_ v: URLResourceValues) -> Int64 {
        Int64(v.totalFileAllocatedSize ?? v.fileAllocatedSize ?? v.fileSize ?? 0)
    }

    /// Tổng dung lượng thư mục (đệ quy, không đi theo symlink). Trả về (byte, số file).
    /// Gọi trong Task thì dừng được khi Task bị hủy.
    static func directorySize(_ url: URL) -> (Int64, Int) {
        var total: Int64 = 0
        var count = 0
        guard let en = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { _, _ in true }   // bỏ qua mục không đọc được
        ) else { return (0, 0) }
        let keySet = Set(keys)
        for case let u as URL in en {
            if Task.isCancelled { break }
            guard let v = try? u.resourceValues(forKeys: keySet) else { continue }
            if v.isSymbolicLink == true || v.isDirectory == true { continue }
            total += fileSize(v)
            count += 1
        }
        return (total, count)
    }

    static func list(_ url: URL) -> Result<[FolderEntry], Error> {
        do {
            let urls = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: [])
            let keySet = Set(keys)
            let out = urls.map { u -> FolderEntry in
                let v = try? u.resourceValues(forKeys: keySet)
                let isDir = (v?.isDirectory ?? false) && !(v?.isSymbolicLink ?? false)
                return FolderEntry(url: u,
                                   isDirectory: isDir,
                                   size: isDir ? nil : (v.map(fileSize) ?? 0),
                                   itemCount: isDir ? nil : 1)
            }
            return .success(out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending })
        } catch {
            return .failure(error)
        }
    }
}

@MainActor
final class FolderScanner: ObservableObject {
    @Published var entries: [FolderEntry] = []
    @Published var total: Int64 = 0
    @Published var isScanning = false
    @Published var error: String?

    private var task: Task<Void, Never>?

    func load(_ url: URL) {
        task?.cancel()
        entries = []
        total = 0
        error = nil
        isScanning = true
        task = Task {
            let result = await Task.detached(priority: .userInitiated) { FS.list(url) }.value
            switch result {
            case .failure(let e):
                error = e.localizedDescription
                isScanning = false
                return
            case .success(let list):
                entries = list
                total = list.compactMap(\.size).reduce(0, +)
            }

            let dirs = entries.filter(\.isDirectory).map(\.url)
            await withTaskGroup(of: (URL, Int64, Int).self) { group in
                for d in dirs {
                    group.addTask {
                        let (s, c) = FS.directorySize(d)
                        return (d, s, c)
                    }
                }
                for await (u, s, c) in group {
                    if let i = entries.firstIndex(where: { $0.url == u }) {
                        entries[i].size = s
                        entries[i].itemCount = c
                        total += s
                    }
                }
            }
            if !Task.isCancelled {
                entries.sort { ($0.size ?? 0) > ($1.size ?? 0) }
            }
            isScanning = false
        }
    }

    func cancel() { task?.cancel() }

    @discardableResult
    func delete(_ e: FolderEntry) -> Bool {
        do {
            try FileManager.default.removeItem(at: e.url)
            entries.removeAll { $0.url == e.url }
            total -= e.size ?? 0
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
}
