#if PRIVATE_APIS
import SwiftUI

struct LabView: View {
    @State private var battery: Result<[(String, String)], ProbeError> = .success([])
    @State private var gpu: Result<[(String, String)], ProbeError> = .success([])
    @State private var gestalt: [(String, String)] = []
    private let tick = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Tab này gọi private API qua dlopen/dlsym, chỉ có trong bản Debug. Trên máy không jailbreak, nhiều mục có thể bị sandbox chặn hoặc đổi theo bản iOS.")
                        .font(.footnote).foregroundStyle(.secondary)
                }

                resultSection("Pin (IOKit · AppleSmartBattery)", battery)
                resultSection("GPU (IOKit · IOAccelerator)", gpu)

                Section("MobileGestalt") {
                    ForEach(Array(gestalt.enumerated()), id: \.offset) { _, row in
                        LabeledContent(row.0, value: row.1)
                    }
                }

                Section("Công cụ khám phá") {
                    NavigationLink("Dung lượng từng app (LSApplicationWorkspace)") { InstalledAppsView() }
                    NavigationLink("Tiến trình đang chạy") { ProcessListView() }
                    NavigationLink("Trình khám phá IORegistry") { RegistryExplorerView() }
                }
            }
            .navigationTitle("Thử nghiệm")
            .toolbar {
                Button { refresh() } label: { Image(systemName: "arrow.clockwise") }
            }
        }
        .onAppear { refresh(); gestalt = PrivateAPI.gestaltRows() }
        .onReceive(tick) { _ in refresh() }
    }

    private func refresh() {
        battery = PrivateAPI.batteryRows()
        gpu = PrivateAPI.gpuRows()
    }

    @ViewBuilder
    private func resultSection(_ title: String, _ r: Result<[(String, String)], ProbeError>) -> some View {
        Section(title) {
            switch r {
            case .success(let rows):
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    LabeledContent(row.0, value: row.1)
                }
            case .failure(let e):
                Label(e.description, systemImage: "lock.fill").foregroundStyle(.orange)
            }
        }
    }
}

struct InstalledAppsView: View {
    @State private var result: Result<[AppUsage], ProbeError>?

    var body: some View {
        List {
            switch result {
            case .success(let apps):
                Section("\(apps.count) app · tổng \(sizeString(apps.reduce(0) { $0 + $1.total }))") {
                    ForEach(apps) { a in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(a.name)
                                Text("App \(sizeString(a.staticBytes)) · Dữ liệu \(sizeString(a.dynamicBytes))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(sizeString(a.total)).font(.callout.monospacedDigit())
                        }
                    }
                }
            case .failure(let e):
                Section {
                    Label(e.description, systemImage: "lock.fill").foregroundStyle(.orange)
                    Text("Từ iOS 12.2 trở đi, đọc danh sách app đã cài cần entitlement riêng của Apple. Máy không jailbreak thường trả về rỗng ở đây.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            case nil:
                ProgressView()
            }
        }
        .navigationTitle("Dung lượng từng app")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { result = PrivateAPI.installedApps() }
    }
}

struct ProcessListView: View {
    @State private var procs: [ProcInfo] = []
    @State private var query = ""

    private var filtered: [ProcInfo] {
        query.isEmpty ? procs : procs.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            Section {
                Text("\(procs.count) tiến trình. RAM (phys_footprint) chỉ đọc được nếu sandbox cho phép; thường chỉ có của chính app này.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(filtered) { p in
                HStack {
                    VStack(alignment: .leading) {
                        Text(p.name)
                        Text("pid \(p.id)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(p.footprint.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .memory) } ?? "—")
                        .font(.callout.monospacedDigit())
                }
            }
        }
        .searchable(text: $query)
        .navigationTitle("Tiến trình")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button { procs = PrivateAPI.processList() } label: { Image(systemName: "arrow.clockwise") } }
        .onAppear { procs = PrivateAPI.processList() }
    }
}

struct RegistryExplorerView: View {
    @State private var className = "AppleSmartBattery"
    @State private var props: [(String, String)] = []
    @State private var error: String?
    @State private var query = ""

    private let presets = ["AppleSmartBattery", "IOAccelerator", "AppleARMPMUCharger", "IOPMrootDomain",
                           "IOPlatformExpertDevice", "AppleARMIODevice", "IOHIDSystem", "AppleBCMWLANCore"]

    private var filtered: [(String, String)] {
        query.isEmpty ? props : props.filter { $0.0.localizedCaseInsensitiveContains(query) || $0.1.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            Section {
                HStack {
                    TextField("Tên class IOKit", text: $className)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Đọc") { load() }.buttonStyle(.borderedProminent)
                }
                Menu("Gợi ý class") {
                    ForEach(presets, id: \.self) { p in Button(p) { className = p; load() } }
                }
            }
            if let error {
                Section { Label(error, systemImage: "lock.fill").foregroundStyle(.orange) }
            }
            Section("\(filtered.count) thuộc tính") {
                ForEach(Array(filtered.enumerated()), id: \.offset) { _, kv in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kv.0).font(.footnote.bold())
                        Text(kv.1).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
            }
        }
        .searchable(text: $query)
        .navigationTitle("IORegistry")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { load() }
    }

    private func load() {
        do {
            let d = try PrivateAPI.registryProperties(className: className)
            props = d.keys.sorted().map { ($0, PrivateAPI.describe(d[$0]!)) }
            error = nil
        } catch {
            props = []
            self.error = "\(error)"
        }
    }
}
#endif
