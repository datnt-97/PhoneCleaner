import SwiftUI
import Photos

struct CleanerView: View {
    @EnvironmentObject var model: CleanerModel

    var body: some View {
        NavigationStack {
            Group {
                if model.isAuthorized {
                    content
                } else if model.access == .notDetermined {
                    message("Cần quyền truy cập Ảnh để tìm ảnh trùng, screenshot và video nặng.",
                            button: "Cho phép truy cập Ảnh") {
                        Task {
                            await model.requestAccess()
                            await model.scanIfNeeded()
                        }
                    }
                } else {
                    message("Quyền truy cập Ảnh đang bị tắt. Hãy bật trong Cài đặt.",
                            button: "Mở Cài đặt") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                }
            }
            .navigationTitle("Dọn dẹp")
        }
        .task {
            model.refreshAccess()
            await model.scanIfNeeded()
        }
    }

    private var content: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "sparkles")
                        .font(.title2).foregroundStyle(.white)
                        .frame(width: 48, height: 48)
                        .background(Color.blue.gradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Có thể dọn ≈ \(sizeString(model.totalSavings))").font(.headline)
                        Text(model.isScanning ? model.statusText : "Từ ảnh trùng, screenshot và video lớn")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if model.isScanning {
                    ProgressView(value: model.progress)
                }
            }

            Section("Chọn mục để dọn") {
                NavigationLink { AssetListView(kind: .duplicates) } label: {
                    row("Ảnh trùng / giống nhau", icon: "square.on.square", color: .orange,
                        subtitle: "\(model.duplicateGroups.count) nhóm · \(model.duplicateGroups.reduce(0) { $0 + $1.assets.count }) ảnh",
                        size: model.dupSavings)
                }
                NavigationLink { AssetListView(kind: .screenshots) } label: {
                    row("Screenshot", icon: "camera.viewfinder", color: .teal,
                        subtitle: "\(model.screenshots.first?.assets.count ?? 0) ảnh",
                        size: model.screenshotBytes)
                }
                NavigationLink { AssetListView(kind: .videos) } label: {
                    row("Video dung lượng lớn", icon: "video.fill", color: .pink,
                        subtitle: "Top \(model.largeVideos.first?.assets.count ?? 0) video nặng nhất",
                        size: model.videoBytes)
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Độ nhạy khi tìm ảnh giống nhau")
                    Slider(value: $model.threshold, in: 0.05...0.8) { editing in
                        if !editing { model.regroup() }
                    }
                    Text("Ngưỡng \(String(format: "%.2f", model.threshold)): thấp = chỉ ảnh gần như y hệt, cao = gom cả ảnh chụp liên tiếp. Quét \(CleanerModel.maxPhotos) ảnh mới nhất.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }

            Section {
                Button { Task { await model.scan() } } label: {
                    Label("Quét lại", systemImage: "arrow.clockwise")
                }
                .disabled(model.isScanning)
            } footer: {
                if model.access == .limited {
                    Text("Bạn đang cấp quyền truy cập giới hạn, chỉ quét được ảnh đã chọn.")
                }
            }
        }
    }

    private func row(_ title: String, icon: String, color: Color, subtitle: String, size: Int64) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(subtitle).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            Text(size > 0 ? "≈ \(sizeString(size))" : "")
                .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private func message(_ text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 48)).foregroundStyle(.tint)
            Text(text).multilineTextAlignment(.center)
            Button(button, action: action).buttonStyle(.borderedProminent)
        }
        .padding()
    }
}
