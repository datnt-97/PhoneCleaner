import Photos
import UIKit
import Vision

struct AssetGroup: Identifiable {
    let id = UUID()
    var assets: [PHAsset]
}

enum CleanKind {
    case duplicates, screenshots, videos

    var title: String {
        switch self {
        case .duplicates: return "Ảnh trùng / giống nhau"
        case .screenshots: return "Screenshot"
        case .videos: return "Video dung lượng lớn"
        }
    }
}

@MainActor
final class CleanerModel: ObservableObject {
    @Published var access: PHAuthorizationStatus = .notDetermined
    @Published var duplicateGroups: [AssetGroup] = []
    @Published var screenshots: [AssetGroup] = []
    @Published var largeVideos: [AssetGroup] = []
    @Published var dupSavings: Int64 = 0
    @Published var screenshotBytes: Int64 = 0
    @Published var videoBytes: Int64 = 0
    @Published var isScanning = false
    @Published var progress: Double = 0
    @Published var statusText = ""
    @Published var scannedPhotoCount = 0
    /// Khoảng cách feature-print càng nhỏ càng giống. 0 = y hệt.
    @Published var threshold: Float = 0.3

    nonisolated static let maxPhotos = 3000    // quét tối đa N ảnh mới nhất
    nonisolated static let window = 40         // chỉ so sánh với 40 ảnh kế tiếp theo thời gian
    nonisolated static let concurrency = 6     // số ảnh xử lý song song

    private(set) var hasScanned = false
    private var scannedAssets: [PHAsset] = []
    private var prints: [VNFeaturePrintObservation?] = []
    private var savingsTask: Task<Void, Never>?

    var isAuthorized: Bool { access == .authorized || access == .limited }
    var totalSavings: Int64 { dupSavings + screenshotBytes + videoBytes }

    func groups(for kind: CleanKind) -> [AssetGroup] {
        switch kind {
        case .duplicates: return duplicateGroups
        case .screenshots: return screenshots
        case .videos: return largeVideos
        }
    }

    // MARK: - Quyền truy cập

    func refreshAccess() {
        access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    func requestAccess() async {
        access = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    // MARK: - Quét

    func scanIfNeeded() async {
        if !hasScanned { await scan() }
    }

    func scan() async {
        guard !isScanning, isAuthorized else { return }
        isScanning = true
        progress = 0
        defer { isScanning = false; hasScanned = true }

        statusText = "Đang tìm screenshot và video…"
        let (shots, vids) = await Self.quickScan()
        screenshots = shots.isEmpty ? [] : [AssetGroup(assets: shots)]
        largeVideos = vids.isEmpty ? [] : [AssetGroup(assets: vids)]
        updateSavings()

        statusText = "Đang phân tích ảnh giống nhau…"
        let assets = await Self.fetchRecentPhotos(limit: Self.maxPhotos)
        scannedPhotoCount = assets.count
        let result = await Self.computePrints(assets) { [weak self] v in
            Task { @MainActor in self?.progress = v }
        }
        scannedAssets = assets
        prints = result
        regroup()
        progress = 1
        statusText = "Đã quét \(assets.count) ảnh"

        Caches.prints.prune(keeping: Set(assets.map(\.cacheKey)))
        Caches.prints.save()
    }

    /// Gom nhóm lại theo ngưỡng hiện tại (không phải tính lại feature print).
    func regroup() {
        let idx = Self.group(prints: prints, threshold: threshold, window: Self.window)
        duplicateGroups = idx.map { AssetGroup(assets: $0.map { scannedAssets[$0] }) }
        updateSavings()
    }

    /// Tính dung lượng có thể tiết kiệm, chạy nền và dùng cache.
    func updateSavings() {
        let dups = duplicateGroups.flatMap { $0.assets.dropFirst() }
        let shots = screenshots.first?.assets ?? []
        let vids = largeVideos.first?.assets ?? []
        savingsTask?.cancel()
        savingsTask = Task {
            let r = await Task.detached(priority: .utility) { () -> (Int64, Int64, Int64) in
                let d = dups.reduce(Int64(0)) { $0 + AssetSize.of($1) }
                let s = shots.reduce(Int64(0)) { $0 + AssetSize.of($1) }
                let v = vids.reduce(Int64(0)) { $0 + AssetSize.of($1) }
                Caches.sizes.save()
                return (d, s, v)
            }.value
            guard !Task.isCancelled else { return }
            dupSavings = r.0
            screenshotBytes = r.1
            videoBytes = r.2
        }
    }

    // MARK: - Xóa

    func delete(_ assets: [PHAsset]) async -> Bool {
        guard !assets.isEmpty else { return true }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets as NSArray)
            }
            let ids = Set(assets.map(\.localIdentifier))
            func strip(_ gs: [AssetGroup], minCount: Int) -> [AssetGroup] {
                gs.compactMap { g in
                    let rest = g.assets.filter { !ids.contains($0.localIdentifier) }
                    return rest.count >= minCount ? AssetGroup(assets: rest) : nil
                }
            }
            duplicateGroups = strip(duplicateGroups, minCount: 2)
            screenshots = strip(screenshots, minCount: 1)
            largeVideos = strip(largeVideos, minCount: 1)
            updateSavings()
            return true
        } catch {
            return false // người dùng bấm Hủy hoặc lỗi
        }
    }

    // MARK: - Công việc nặng (chạy ngoài main actor)

    nonisolated static func quickScan() async -> ([PHAsset], [PHAsset]) {
        let sopts = PHFetchOptions()
        sopts.predicate = NSPredicate(format: "(mediaSubtypes & %d) != 0", PHAssetMediaSubtype.photoScreenshot.rawValue)
        sopts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        var shots: [PHAsset] = []
        PHAsset.fetchAssets(with: .image, options: sopts).enumerateObjects { a, _, _ in shots.append(a) }

        var vids: [PHAsset] = []
        PHAsset.fetchAssets(with: .video, options: nil).enumerateObjects { a, _, _ in vids.append(a) }
        // Tính dung lượng song song, có cache.
        var sizes = [Int64](repeating: 0, count: vids.count)
        let all = vids
        sizes.withUnsafeMutableBufferPointer { buf in
            let b = buf
            DispatchQueue.concurrentPerform(iterations: all.count) { i in b[i] = AssetSize.of(all[i]) }
        }
        Caches.sizes.save()
        let order = vids.indices.sorted { sizes[$0] > sizes[$1] }.prefix(50)
        return (shots, order.map { vids[$0] })
    }

    nonisolated static func fetchRecentPhotos(limit: Int) async -> [PHAsset] {
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        opts.fetchLimit = limit
        var out: [PHAsset] = []
        PHAsset.fetchAssets(with: .image, options: opts).enumerateObjects { a, _, _ in out.append(a) }
        return out
    }

    /// Tính feature print song song (giới hạn số luồng), ảnh đã có trong cache thì bỏ qua.
    nonisolated static func computePrints(
        _ assets: [PHAsset],
        progress: @escaping @Sendable (Double) -> Void
    ) async -> [VNFeaturePrintObservation?] {
        let n = assets.count
        var out = [VNFeaturePrintObservation?](repeating: nil, count: n)
        guard n > 0 else { return out }
        await withTaskGroup(of: (Int, VNFeaturePrintObservation?).self) { group in
            var next = 0
            for _ in 0..<min(concurrency, n) {
                let i = next; next += 1
                let a = assets[i]
                group.addTask { (i, await featurePrint(for: a)) }
            }
            var done = 0
            for await (i, p) in group {
                out[i] = p
                done += 1
                if done % 20 == 0 { progress(Double(done) / Double(n)) }
                if next < n {
                    let j = next; next += 1
                    let a = assets[j]
                    group.addTask { (j, await featurePrint(for: a)) }
                }
            }
        }
        return out
    }

    nonisolated static func featurePrint(for a: PHAsset) async -> VNFeaturePrintObservation? {
        let key = a.cacheKey
        if let data = Caches.prints.get(key),
           let obs = try? NSKeyedUnarchiver.unarchivedObject(ofClass: VNFeaturePrintObservation.self, from: data) {
            return obs
        }
        guard let img = await thumbnail(a, side: 160, fast: true),
              let obs = featurePrint(img) else { return nil }
        if let data = try? NSKeyedArchiver.archivedData(withRootObject: obs, requiringSecureCoding: true) {
            Caches.prints.set(key, data)
        }
        return obs
    }

    nonisolated static func featurePrint(_ image: UIImage) -> VNFeaturePrintObservation? {
        guard let cg = image.cgImage else { return nil }
        let req = VNGenerateImageFeaturePrintRequest()
        req.imageCropAndScaleOption = .scaleFill
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try? handler.perform([req])
        return req.results?.first
    }

    nonisolated static func group(prints: [VNFeaturePrintObservation?], threshold: Float, window: Int) -> [[Int]] {
        var used = Set<Int>()
        var out: [[Int]] = []
        for i in prints.indices {
            guard !used.contains(i), let a = prints[i] else { continue }
            var g = [i]
            for j in (i + 1)..<min(i + 1 + window, prints.count) {
                guard !used.contains(j), let b = prints[j] else { continue }
                var d: Float = 0
                if let _ = try? a.computeDistance(&d, to: b), d < threshold { g.append(j) }
            }
            if g.count > 1 {
                used.formUnion(g)
                out.append(g)
            }
        }
        return out
    }

    // MARK: - Ảnh thu nhỏ

    nonisolated static func thumbnail(_ asset: PHAsset, side: CGFloat, fast: Bool = false) async -> UIImage? {
        await withCheckedContinuation { cont in
            let o = PHImageRequestOptions()
            o.deliveryMode = fast ? .fastFormat : .highQualityFormat
            o.resizeMode = .fast
            o.isNetworkAccessAllowed = false   // bỏ qua ảnh chỉ có trên iCloud
            o.isSynchronous = false
            let once = Once()
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: side, height: side),
                contentMode: .aspectFill,
                options: o
            ) { img, info in
                // Chế độ fast chỉ trả một lần; chế độ chất lượng cao có thể trả bản nháp trước.
                if !fast, (info?[PHImageResultIsDegradedKey] as? Bool) == true { return }
                once.run { cont.resume(returning: img) }
            }
        }
    }
}
