import SwiftUI
import Photos
import UniformTypeIdentifiers

struct MediaBucket {
    var count = 0
    var bytes: Int64 = 0
}

struct PhotoStats {
    var photos = MediaBucket()
    var screenshots = MediaBucket()
    var live = MediaBucket()
    var videos = MediaBucket()
    var totalBytes: Int64 { photos.bytes + screenshots.bytes + live.bytes + videos.bytes }
    var totalCount: Int { photos.count + screenshots.count + live.count + videos.count }

    mutating func merge(_ o: PhotoStats) {
        photos.count += o.photos.count; photos.bytes += o.photos.bytes
        screenshots.count += o.screenshots.count; screenshots.bytes += o.screenshots.bytes
        live.count += o.live.count; live.bytes += o.live.bytes
        videos.count += o.videos.count; videos.bytes += o.videos.bytes
    }
}

struct SandboxItem: Identifiable {
    let id: String
    let name: String
    let url: URL
    var size: Int64?
}

/// Dùng chung cho Trang chủ và tab Dung lượng, nên chỉ phân tích một lần.
@MainActor
final class StorageModel: ObservableObject {
    @Published var diskTotal: Int64 = 0
    @Published var diskFree: Int64 = 0          // còn trống (gồm cả phần iOS tự giải phóng được)
    @Published var diskPurgeable: Int64 = 0
    @Published var sandbox: [SandboxItem] = []
    @Published var photoStats: PhotoStats?
    @Published var isScanningPhotos = false
    @Published var photoProgress: Double = 0

    var diskUsed: Int64 { max(0, diskTotal - diskFree) }
    var diskUsedFraction: Double { diskTotal == 0 ? 0 : Double(diskUsed) / Double(diskTotal) }
    var sandboxTotal: Int64 {
        // Library đã gồm Caches nên không cộng Caches hai lần.
        sandbox.filter { $0.id != "caches" }.compactMap(\.size).reduce(0, +)
    }

    func refreshDisk() {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
        ]
        guard let v = try? url.resourceValues(forKeys: keys) else { return }
        diskTotal = Int64(v.volumeTotalCapacity ?? 0)
        let real = Int64(v.volumeAvailableCapacity ?? 0)
        let important = v.volumeAvailableCapacityForImportantUsage ?? real
        diskFree = important
        diskPurgeable = max(0, important - real)
    }

    // MARK: - Thư mục của app

    private var fm: FileManager { .default }

    func loadSandbox() {
        let urls: [(String, String, URL)] = [
            ("documents", "Documents", fm.urls(for: .documentDirectory, in: .userDomainMask)[0]),
            ("library", "Library (gồm Caches)", fm.urls(for: .libraryDirectory, in: .userDomainMask)[0]),
            ("caches", "  └ Caches", fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]),
            ("tmp", "tmp", URL(fileURLWithPath: NSTemporaryDirectory())),
            ("bundle", "Gói ứng dụng (.app)", Bundle.main.bundleURL),
        ]
        sandbox = urls.map { SandboxItem(id: $0.0, name: $0.1, url: $0.2, size: nil) }
        for item in sandbox {
            let id = item.id, url = item.url
            Task {
                let (s, _) = await Task.detached(priority: .utility) { FS.directorySize(url) }.value
                if let i = sandbox.firstIndex(where: { $0.id == id }) { sandbox[i].size = s }
            }
        }
    }

    func clearAppCache() {
        let dirs = [fm.urls(for: .cachesDirectory, in: .userDomainMask)[0], URL(fileURLWithPath: NSTemporaryDirectory())]
        for d in dirs {
            let items = (try? fm.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? []
            for i in items { try? fm.removeItem(at: i) }
        }
        loadSandbox()
        refreshDisk()
    }

    // MARK: - Thư viện ảnh

    func scanPhotosIfNeeded() async {
        if photoStats == nil { await scanPhotos() }
    }

    func scanPhotos() async {
        guard !isScanningPhotos else { return }
        isScanningPhotos = true
        photoProgress = 0
        let stats = await Self.computePhotoStats { [weak self] p in
            Task { @MainActor in self?.photoProgress = p }
        }
        photoStats = stats
        isScanningPhotos = false
    }

    /// Tính song song trên mọi nhân CPU, dung lượng từng ảnh được cache nên lần sau gần như tức thì.
    nonisolated static func computePhotoStats(progress: @escaping @Sendable (Double) -> Void) async -> PhotoStats {
        let result = PHAsset.fetchAssets(with: nil)
        let n = result.count
        guard n > 0 else { return PhotoStats() }
        var list = [PHAsset]()
        list.reserveCapacity(n)
        result.enumerateObjects { a, _, _ in list.append(a) }
        let assets = list

        let stripes = max(2, ProcessInfo.processInfo.activeProcessorCount)
        var partial = [PhotoStats](repeating: PhotoStats(), count: stripes)
        let counter = Counter()
        partial.withUnsafeMutableBufferPointer { buf in
            let out = buf
            DispatchQueue.concurrentPerform(iterations: stripes) { s in
                var st = PhotoStats()
                var i = s
                var local = 0
                while i < n {
                    let a = assets[i]
                    let size = AssetSize.of(a)
                    if a.mediaType == .video {
                        st.videos.count += 1; st.videos.bytes += size
                    } else if a.mediaSubtypes.contains(.photoScreenshot) {
                        st.screenshots.count += 1; st.screenshots.bytes += size
                    } else if a.mediaSubtypes.contains(.photoLive) {
                        st.live.count += 1; st.live.bytes += size
                    } else {
                        st.photos.count += 1; st.photos.bytes += size
                    }
                    i += stripes
                    local += 1
                    if local % 100 == 0 { progress(Double(counter.add(100)) / Double(n)) }
                }
                out[s] = st
            }
        }
        Caches.sizes.prune(keeping: Set(assets.map(\.cacheKey)))
        Caches.sizes.save()

        var total = PhotoStats()
        for p in partial { total.merge(p) }
        return total
    }
}

struct StorageView: View {
    @EnvironmentObject var cleaner: CleanerModel
    @EnvironmentObject var model: StorageModel

    @State private var showImporter = false
    @State private var showPathAlert = false
    @State private var pathText = "/"
    @State private var openURL: URL?
    @State private var scopedURL: URL?
    @State private var confirmClear = false

    var body: some View {
        NavigationStack {
            List {
                overviewSection
                photosSection
                sandboxSection
                browseSection
            }
            .navigationTitle("Dung lượng")
            .navigationDestination(item: $openURL) { FolderBrowserView(url: $0) }
            .toolbar {
                Button { model.refreshDisk(); model.loadSandbox() } label: { Image(systemName: "arrow.clockwise") }
            }
        }
        .onAppear {
            cleaner.refreshAccess()
            model.refreshDisk()
            if model.sandbox.isEmpty { model.loadSandbox() }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            scopedURL?.stopAccessingSecurityScopedResource()
            _ = url.startAccessingSecurityScopedResource()
            scopedURL = url
            openURL = url
        }
        .alert("Đi tới đường dẫn", isPresented: $showPathAlert) {
            TextField("/var/mobile", text: $pathText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Đi") { openURL = URL(fileURLWithPath: pathText) }
            Button("Hủy", role: .cancel) {}
        } message: {
            Text("Ngoài sandbox của app, hầu hết đường dẫn sẽ bị iOS từ chối.")
        }
        .confirmationDialog("Xóa cache và tmp của app này?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Xóa", role: .destructive) { model.clearAppCache() }
        }
    }

    // MARK: - Tổng quan

    private var overviewSection: some View {
        Section("Bộ nhớ trong") {
            ProgressView(value: model.diskUsedFraction)
            LabeledContent("Tổng", value: sizeString(model.diskTotal))
            LabeledContent("Đã dùng", value: sizeString(model.diskUsed))
            LabeledContent("Còn trống", value: sizeString(model.diskFree))
            if model.diskPurgeable > 0 {
                LabeledContent("Trong đó iOS tự giải phóng được", value: sizeString(model.diskPurgeable))
            }
            if let p = model.photoStats {
                let known = p.totalBytes + model.sandboxTotal
                LabeledContent("Hệ thống, app khác (ước tính)", value: sizeString(max(0, model.diskUsed - known)))
            }
        }
    }

    // MARK: - Ảnh

    @ViewBuilder
    private var photosSection: some View {
        Section {
            if !cleaner.isAuthorized {
                Text("Cần quyền truy cập Ảnh. Vào tab Dọn dẹp để cấp quyền.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if model.isScanningPhotos {
                ProgressView(value: model.photoProgress)
                Text("Đang tính dung lượng ảnh và video…").font(.footnote).foregroundStyle(.secondary)
            } else if let p = model.photoStats {
                mediaRow("Ảnh", "photo", p.photos, total: p.totalBytes)
                mediaRow("Live Photo", "livephoto", p.live, total: p.totalBytes)
                mediaRow("Screenshot", "camera.viewfinder", p.screenshots, total: p.totalBytes)
                mediaRow("Video", "video", p.videos, total: p.totalBytes)
                LabeledContent("Tổng thư viện", value: "\(p.totalCount) mục · \(sizeString(p.totalBytes))").bold()
                NavigationLink("Video nặng nhất") { AssetListView(kind: .videos) }
                Button("Phân tích lại") { Task { await model.scanPhotos() } }
            } else {
                Button("Phân tích thư viện ảnh") { Task { await model.scanPhotos() } }
            }
        } header: {
            Text("Thư viện ảnh")
        } footer: {
            if model.photoStats != nil {
                Text("Là kích thước gốc theo thư viện, gồm cả phần đã nằm trên iCloud nên có thể lớn hơn dung lượng thật trên máy.")
            }
        }
    }

    private func mediaRow(_ title: String, _ icon: String, _ b: MediaBucket, total: Int64) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label(title, systemImage: icon)
                Spacer()
                Text("\(b.count) · \(sizeString(b.bytes))").font(.callout.monospacedDigit())
            }
            ProgressView(value: total == 0 ? 0 : Double(b.bytes) / Double(total))
        }
    }

    // MARK: - Sandbox

    private var sandboxSection: some View {
        Section {
            ForEach(model.sandbox) { item in
                NavigationLink {
                    FolderBrowserView(url: item.url, title: item.name.trimmingCharacters(in: .whitespaces))
                } label: {
                    HStack {
                        Text(item.name)
                        Spacer()
                        Text(item.size.map(sizeString) ?? "…").foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            Button("Xóa cache và tmp của app", role: .destructive) { confirmClear = true }
        } header: {
            Text("Thư mục của app này")
        } footer: {
            Text("iOS chỉ cho một app xem dung lượng của chính nó. Cache của app khác hay của hệ thống không đọc được.")
        }
    }

    // MARK: - Duyệt thư mục

    private var browseSection: some View {
        Section("Duyệt thư mục") {
            NavigationLink("Thư mục Home của app") {
                FolderBrowserView(url: URL(fileURLWithPath: NSHomeDirectory()), title: "Home")
            }
            Button("Chọn thư mục từ Files…") { showImporter = true }
            Button("Đi tới đường dẫn…") { showPathAlert = true }
            NavigationLink("Ứng dụng đã cài") { AppsView() }
        }
    }
}
