import Foundation
import Photos

/// Cache bền vững trên đĩa (Library/Caches), an toàn khi gọi từ nhiều luồng.
/// Lần quét thứ hai trở đi gần như tức thì vì không phải tính lại dung lượng và feature print.
final class PersistentCache<V: Codable>: @unchecked Sendable {
    private var dict: [String: V] = [:]
    private let lock = NSLock()
    private let url: URL
    private var dirty = false

    init(name: String) {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        url = dir.appendingPathComponent("\(name).plist")
        if let data = try? Data(contentsOf: url),
           let d = try? PropertyListDecoder().decode([String: V].self, from: data) {
            dict = d
        }
    }

    func get(_ key: String) -> V? {
        lock.lock(); defer { lock.unlock() }
        return dict[key]
    }

    func set(_ key: String, _ value: V) {
        lock.lock()
        dict[key] = value
        dirty = true
        lock.unlock()
    }

    func prune(keeping keys: Set<String>) {
        lock.lock()
        let before = dict.count
        dict = dict.filter { keys.contains($0.key) }
        if dict.count != before { dirty = true }
        lock.unlock()
    }

    func save() {
        lock.lock()
        let snapshot = dict
        let needs = dirty
        dirty = false
        lock.unlock()
        guard needs else { return }
        let enc = PropertyListEncoder()
        enc.outputFormat = .binary
        if let data = try? enc.encode(snapshot) { try? data.write(to: url, options: .atomic) }
    }
}

enum Caches {
    static let sizes = PersistentCache<Int64>(name: "asset-sizes")
    static let prints = PersistentCache<Data>(name: "asset-prints")
}

extension PHAsset {
    /// Khóa cache: đổi khi ảnh bị chỉnh sửa.
    var cacheKey: String {
        "\(localIdentifier)|\(Int(modificationDate?.timeIntervalSince1970 ?? 0))"
    }
}

enum AssetSize {
    /// Tổng dung lượng gốc của asset (gồm cả file đi kèm như video của Live Photo), có cache.
    static func of(_ a: PHAsset) -> Int64 {
        let key = a.cacheKey
        if let v = Caches.sizes.get(key) { return v }
        let v = PHAssetResource.assetResources(for: a).reduce(Int64(0)) {
            $0 + (($1.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0)
        }
        Caches.sizes.set(key, v)
        return v
    }
}

/// Đảm bảo continuation chỉ được resume đúng một lần.
final class Once: @unchecked Sendable {
    private var done = false
    private let lock = NSLock()
    func run(_ f: () -> Void) {
        lock.lock(); defer { lock.unlock() }
        if !done { done = true; f() }
    }
}

/// Bộ đếm an toàn luồng, dùng cho tiến độ khi chạy song song.
final class Counter: @unchecked Sendable {
    private var v = 0
    private let lock = NSLock()
    func add(_ n: Int) -> Int {
        lock.lock(); defer { lock.unlock() }
        v += n
        return v
    }
}
