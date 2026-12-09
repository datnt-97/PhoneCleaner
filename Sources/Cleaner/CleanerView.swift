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
            if model.isScanning {
                Section {
                    ProgressView(value: model.progress)
                    Text(model.statusText).font(.footnote).foregroundStyle(.secondary)
                }
            }

            Section {
                NavigationLink { AssetListView(kind: .duplicates) } label: {
                    row("Ảnh trùng / giống nhau", icon: "square.on.square",
                        count: model.duplicateGroups.reduce(0) { $0 + $1.assets.count },
                        suffix: "ảnh · \(model.duplicateGroups.count) nhóm")
                }
                NavigationLink { AssetListView(kind: .screenshots) } label: {
                    row("Screenshot", icon: "camera.viewfinder",
                        count: model.screenshots.first?.assets.count ?? 0, suffix: "ảnh")
                }
                NavigationLink { AssetListView(kind: .videos) } label: {
                    row("Video dung lượng lớn", icon: "video",
                        count: model.largeVideos.first?.assets.count ?? 0, suffix: "video (top 50)")
                }
            }

            Section("Độ nhạy khi tìm ảnh giống nhau") {
                Slider(value: $model.threshold, in: 0.05...0.8) { editing in
                    if !editing { model.regroup() }
                }
                Text("Ngưỡng \(String(format: "%.2f", model.threshold)) · thấp = chỉ ảnh gần như y hệt, cao = gom cả ảnh chụp liên tiếp. Chỉ quét \(CleanerModel.maxPhotos) ảnh mới nhất.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section {
                Button("Quét lại") { Task { await model.scan() } }
                    .disabled(model.isScanning)
            } footer: {
                if model.access == .limited {
                    Text("Bạn đang cấp quyền truy cập giới hạn, chỉ quét được ảnh đã chọn.")
                }
            }
        }
    }

    private func row(_ title: String, icon: String, count: Int, suffix: String) -> some View {
        HStack {
            Image(systemName: icon).frame(width: 28).foregroundStyle(.tint)
            VStack(alignment: .leading) {
                Text(title)
                Text("\(count) \(suffix)").font(.footnote).foregroundStyle(.secondary)
            }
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
