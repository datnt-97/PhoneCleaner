import SwiftUI

struct HomeView: View {
    @EnvironmentObject var cleaner: CleanerModel
    @EnvironmentObject var storage: StorageModel
    @Binding var tab: Int

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    storageCard
                    savingsCard
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        link(.duplicates, "Ảnh trùng", "square.on.square", .orange,
                             value: "\(cleaner.duplicateGroups.count) nhóm",
                             subtitle: "Tiết kiệm ≈ \(sizeString(cleaner.dupSavings))")
                        link(.screenshots, "Screenshot", "camera.viewfinder", .teal,
                             value: "\(cleaner.screenshots.first?.assets.count ?? 0) ảnh",
                             subtitle: "≈ \(sizeString(cleaner.screenshotBytes))")
                        link(.videos, "Video nặng", "video.fill", .pink,
                             value: sizeString(cleaner.videoBytes),
                             subtitle: "Top \(cleaner.largeVideos.first?.assets.count ?? 0) video lớn nhất")
                        NavigationLink { AppsView() } label: {
                            ActionCard(title: "Ứng dụng", value: "Quản lý",
                                       subtitle: "Xem dung lượng và xóa app",
                                       icon: "square.grid.2x2.fill", color: .indigo)
                        }.buttonStyle(.plain)
                        Button { tab = 2 } label: {
                            ActionCard(title: "Thư mục", value: "Phân tích",
                                       subtitle: "Thư mục nào chiếm nhiều chỗ nhất",
                                       icon: "folder.fill", color: .blue)
                        }.buttonStyle(.plain)
                        Button { tab = 3 } label: {
                            ActionCard(title: "Hệ thống", value: "RAM · CPU",
                                       subtitle: "Pin, nhiệt độ, thông tin máy",
                                       icon: "cpu", color: .green)
                        }.buttonStyle(.plain)
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Phone Cleaner")
        }
        .task {
            storage.refreshDisk()
            cleaner.refreshAccess()
            guard cleaner.isAuthorized else { return }
            // Hai việc nặng chạy song song, kết quả hiện dần khi xong.
            async let a: () = cleaner.scanIfNeeded()
            async let b: () = storage.scanPhotosIfNeeded()
            _ = await (a, b)
        }
    }

    // MARK: - Thẻ dung lượng

    private var storageCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 20) {
                    ZStack {
                        RingGauge(progress: storage.diskUsedFraction)
                        VStack(spacing: 0) {
                            Text("\(Int(storage.diskUsedFraction * 100))%").font(.title.bold())
                            Text("đã dùng").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .frame(width: 110, height: 110)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(sizeString(storage.diskUsed)).font(.title2.bold())
                        Text("trên \(sizeString(storage.diskTotal))").foregroundStyle(.secondary)
                        Text("Còn trống \(sizeString(storage.diskFree))")
                            .font(.subheadline.weight(.medium)).foregroundStyle(.green)
                    }
                }

                if let p = storage.photoStats {
                    let media = p.photos.bytes + p.live.bytes + p.screenshots.bytes
                    let appData = storage.sandboxTotal
                    let other = max(0, storage.diskUsed - media - p.videos.bytes - appData)
                    StackedBar(
                        segments: [
                            BarSegment(label: "Ảnh", value: Double(media), color: .orange),
                            BarSegment(label: "Video", value: Double(p.videos.bytes), color: .pink),
                            BarSegment(label: "Hệ thống, app khác", value: Double(other), color: .gray),
                        ],
                        total: Double(max(storage.diskUsed, 1))
                    )
                } else if storage.isScanningPhotos {
                    HStack(spacing: 8) {
                        ProgressView(value: storage.photoProgress).frame(maxWidth: .infinity)
                        Text("Đang phân tích…").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - Thẻ có thể dọn

    @ViewBuilder
    private var savingsCard: some View {
        if cleaner.isAuthorized {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: "sparkles").foregroundStyle(.yellow)
                        Text(cleaner.isScanning ? "Đang quét…" : "Có thể dọn ngay").font(.headline)
                    }
                    Text("≈ \(sizeString(cleaner.totalSavings))")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                    if cleaner.isScanning {
                        ProgressView(value: cleaner.progress)
                        Text(cleaner.statusText).font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Button { tab = 1 } label: {
                            Text("Dọn dẹp ngay").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    }
                }
            }
        } else {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Cần quyền truy cập Ảnh", systemImage: "photo.on.rectangle.angled").font(.headline)
                    Text("Để tìm ảnh trùng, screenshot và video nặng.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Button {
                        if cleaner.access == .notDetermined {
                            Task {
                                await cleaner.requestAccess()
                                async let a: () = cleaner.scanIfNeeded()
                                async let b: () = storage.scanPhotosIfNeeded()
                                _ = await (a, b)
                            }
                        } else if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Text(cleaner.access == .notDetermined ? "Cho phép" : "Mở Cài đặt").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private func link(_ kind: CleanKind, _ title: String, _ icon: String, _ color: Color,
                      value: String, subtitle: String) -> some View {
        NavigationLink { AssetListView(kind: kind) } label: {
            ActionCard(title: title, value: value, subtitle: subtitle, icon: icon, color: color)
        }
        .buttonStyle(.plain)
    }
}
