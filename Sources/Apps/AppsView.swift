import SwiftUI

/// iOS không cho app thường liệt kê hay xóa app khác. Màn hình này dẫn tới nơi hệ thống làm việc đó,
/// và (chỉ bản Debug) thử đọc danh sách app bằng private API.
struct AppsView: View {
    var body: some View {
        List {
            Section {
                Label {
                    Text("iOS không cho app bên thứ ba xem hay xóa app khác. Việc này phải làm trong Cài đặt của hệ thống.")
                        .font(.subheadline)
                } icon: {
                    Image(systemName: "info.circle.fill").foregroundStyle(.blue)
                }
            }

            Section("Xem dung lượng và xóa app") {
                Button { Self.openStorageSettings() } label: {
                    Label("Mở Dung lượng iPhone", systemImage: "arrow.up.forward.app")
                }
                VStack(alignment: .leading, spacing: 6) {
                    step("1", "Cài đặt, Cài đặt chung, Dung lượng iPhone")
                    step("2", "Danh sách app đã sắp theo dung lượng, chạm vào app muốn xử lý")
                    step("3", "Chọn Gỡ ứng dụng (giữ dữ liệu) hoặc Xóa ứng dụng")
                }
                .font(.footnote)
            }

            Section("Mẹo giải phóng nhanh") {
                Label("Bật Gỡ ứng dụng không dùng (Cài đặt, App Store) để iOS tự gỡ app lâu không mở mà vẫn giữ dữ liệu.", systemImage: "wand.and.stars")
                    .font(.footnote)
                Label("Trong app lớn như Zalo, Facebook, TikTok, hãy xóa cache ngay trong phần cài đặt của chính app đó.", systemImage: "trash.slash")
                    .font(.footnote)
            }

            #if PRIVATE_APIS
            Section {
                NavigationLink("Danh sách app và dung lượng") { InstalledAppsView() }
            } header: {
                Text("Thử nghiệm (private API, chỉ bản Debug)")
            } footer: {
                Text("Thường bị iOS chặn trên máy không jailbreak. Nếu được phép, bạn xem được dung lượng từng app và thử gỡ.")
            }
            #endif
        }
        .navigationTitle("Ứng dụng")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ n: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(n).font(.caption.bold()).foregroundStyle(.white)
                .frame(width: 18, height: 18).background(Color.blue, in: Circle())
            Text(text)
        }
    }

    static func openStorageSettings() {
        #if PRIVATE_APIS
        // Đường dẫn sâu vào Cài đặt, không hợp lệ cho App Store nên chỉ có ở bản Debug.
        if let u = URL(string: "App-prefs:root=General&path=STORAGE_MGMT") {
            UIApplication.shared.open(u, options: [:]) { ok in
                if !ok { openSettings() }
            }
            return
        }
        #endif
        openSettings()
    }

    private static func openSettings() {
        if let u = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(u)
        }
    }
}

#if PRIVATE_APIS
struct InstalledAppsView: View {
    @State private var result: Result<[AppUsage], ProbeError>?
    @State private var query = ""
    @State private var pending: AppUsage?
    @State private var message: String?

    private func filtered(_ apps: [AppUsage]) -> [AppUsage] {
        query.isEmpty ? apps : apps.filter { $0.name.localizedCaseInsensitiveContains(query) || $0.id.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            if let message {
                Section { Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            }
            switch result {
            case .success(let apps):
                Section("\(apps.count) app · tổng \(sizeString(apps.reduce(0) { $0 + $1.total }))") {
                    ForEach(filtered(apps)) { a in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.name)
                                Text("App \(sizeString(a.staticBytes)) · Dữ liệu \(sizeString(a.dynamicBytes))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(sizeString(a.total)).font(.callout.monospacedDigit())
                        }
                        .swipeActions {
                            Button(role: .destructive) { pending = a } label: { Label("Xóa", systemImage: "trash") }
                        }
                    }
                }
            case .failure(let e):
                Section {
                    Label(e.description, systemImage: "lock.fill").foregroundStyle(.orange)
                    Text("Từ iOS 12.2, đọc danh sách app đã cài cần entitlement riêng của Apple. Máy không jailbreak thường trả về rỗng. Hãy dùng nút Mở Dung lượng iPhone ở màn hình trước.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            case nil:
                ProgressView()
            }
        }
        .searchable(text: $query)
        .navigationTitle("Dung lượng từng app")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { result = PrivateAPI.installedApps() }
        .confirmationDialog("Xóa \"\(pending?.name ?? "")\"?",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            titleVisibility: .visible) {
            Button("Xóa app và dữ liệu", role: .destructive) {
                if let a = pending { uninstall(a) }
                pending = nil
            }
        } message: {
            Text("Dữ liệu của app cũng bị mất. Nếu iOS chặn, app sẽ vẫn còn.")
        }
    }

    private func uninstall(_ a: AppUsage) {
        if a.id == Bundle.main.bundleIdentifier {
            message = "Không tự xóa chính app này ở đây."
            return
        }
        _ = PrivateAPI.uninstall(bundleID: a.id)
        Task {
            try? await Task.sleep(for: .seconds(2))
            let r = PrivateAPI.installedApps()
            result = r
            if case .success(let apps) = r, apps.contains(where: { $0.id == a.id }) {
                message = "iOS đã chặn việc xóa \"\(a.name)\". Hãy xóa trong Cài đặt, Dung lượng iPhone."
            } else {
                message = nil
            }
        }
    }
}
#endif
