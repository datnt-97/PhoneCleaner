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
    @Published var isScanning = false
    @Published var progress: Double = 0
    @Published var statusText = ""
    @Published var scannedPhotoCount = 0
    /// Khoảng cách feature-print càng nhỏ càng giống. 0 = y hệt.
    @Published var threshold: Float = 0.3

    static let maxPhotos = 2000   // quét tối đa N ảnh mới nhất
    static let window = 40        // chỉ so sánh với 40 ảnh kế tiếp theo thời gian

    private var hasScanned = false
    private var scannedAssets: [PHAsset] = []
    private var prints: [VNFeaturePrintObservation?] = []

    var isAuthorized: Bool { access == .authorized || access == .limited }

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

        statusText = "Đang phân tích ảnh…"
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
    }

    /// Gom nhóm lại theo ngưỡng hiện tại (không cần tính lại feature print).
    func regroup() {
        let idx = Self.group(prints: prints, threshold: threshold, window: Self.window)
        duplicateGroups = idx.map { AssetGroup(assets: $0.map { scannedAssets[$0] }) }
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

        var vids: [(PHAsset, Int64)] = []
        PHAsset.fetchAssets(with: .video, options: nil).enumerateObjects { a, _, _ in
            vids.append((a, fileSize(a)))
        }
        let top = vids.sorted { $0.1 > $1.1 }.prefix(50).map(\.0)
        return (shots, Array(top))
    }

    nonisolated static func fetchRecentPhotos(limit: Int) async -> [PHAsset] {
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        opts.fetchLimit = limit
        var out: [PHAsset] = []
        PHAsset.fetchAssets(with: .image, options: opts).enumerateObjects { a, _, _ in out.append(a) }
        return out
    }

    nonisolated static func computePrints(
        _ assets: [PHAsset],
        progress: @escaping @Sendable (Double) -> Void
    ) async -> [VNFeaturePrintObservation?] {
        var out: [VNFeaturePrintObservation?] = []
        out.reserveCapacity(assets.count)
        for (i, a) in assets.enumerated() {
            if let img = await thumbnail(a, side: 224) {
                out.append(featurePrint(img))
            } else {
                out.append(nil)
            }
            if i % 10 == 0 { progress(Double(i) / Double(max(assets.count, 1))) }
        }
        return out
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

    // MARK: - Tiện ích

    nonisolated static func thumbnail(_ asset: PHAsset, side: CGFloat) async -> UIImage? {
        await withCheckedContinuation { cont in
            let o = PHImageRequestOptions()
            o.deliveryMode = .highQualityFormat
            o.resizeMode = .fast
            o.isNetworkAccessAllowed = false   // bỏ qua ảnh chỉ có trên iCloud
            o.isSynchronous = false
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: side, height: side),
                contentMode: .aspectFill,
                options: o
            ) { img, info in
                if (info?[PHImageResultIsDegradedKey] as? Bool) == true { return }
                cont.resume(returning: img)
            }
        }
    }

    nonisolated static func fileSize(_ asset: PHAsset) -> Int64 {
        let res = PHAssetResource.assetResources(for: asset)
        return (res.first?.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0
    }
}
