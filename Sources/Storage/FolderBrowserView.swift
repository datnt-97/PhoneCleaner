import SwiftUI

/// Liệt kê thư mục, sắp xếp theo dung lượng giảm dần, bấm vào thư mục con để đi sâu.
struct FolderBrowserView: View {
    let url: URL
    var title: String? = nil

    @StateObject private var scanner = FolderScanner()
    @State private var pendingDelete: FolderEntry?

    var body: some View {
        List {
            Section {
                HStack {
                    Text("Tổng")
                    Spacer()
                    if scanner.isScanning { ProgressView().padding(.trailing, 4) }
                    Text(sizeString(scanner.total)).bold().monospacedDigit()
                }
                Text(url.path)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            if let err = scanner.error {
                Section {
                    Label(err, systemImage: "lock.fill").foregroundStyle(.orange)
                }
            }

            Section("\(scanner.entries.count) mục") {
                ForEach(scanner.entries) { e in
                    if e.isDirectory {
                        NavigationLink {
                            FolderBrowserView(url: e.url)
                        } label: { label(e) }
                            .swipeActions { deleteButton(e) }
                    } else {
                        label(e).swipeActions { deleteButton(e) }
                    }
                }
            }
        }
        .navigationTitle(title ?? (url.lastPathComponent.isEmpty ? "/" : url.lastPathComponent))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button { scanner.load(url) } label: { Image(systemName: "arrow.clockwise") }
        }
        .onAppear {
            if scanner.entries.isEmpty && !scanner.isScanning && scanner.error == nil { scanner.load(url) }
        }
        .confirmationDialog(
            "Xóa \"\(pendingDelete?.name ?? "")\"?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Xóa vĩnh viễn", role: .destructive) {
                if let e = pendingDelete { scanner.delete(e) }
                pendingDelete = nil
            }
        } message: {
            Text("Không thể hoàn tác. Chỉ xóa được nơi sandbox cho phép.")
        }
    }

    private func deleteButton(_ e: FolderEntry) -> some View {
        Button(role: .destructive) { pendingDelete = e } label: { Label("Xóa", systemImage: "trash") }
    }

    private func label(_ e: FolderEntry) -> some View {
        HStack(spacing: 10) {
            Image(systemName: e.isDirectory ? "folder.fill" : "doc")
                .foregroundStyle(e.isDirectory ? Color.blue : Color.secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(e.name).lineLimit(1)
                if let s = e.size {
                    ProgressView(value: min(1, Double(s) / Double(max(scanner.total, 1))))
                        .tint(e.isDirectory ? .blue : .gray)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                if let s = e.size {
                    Text(sizeString(s)).font(.callout.monospacedDigit())
                    if e.isDirectory, let c = e.itemCount {
                        Text("\(c) file").font(.caption2).foregroundStyle(.secondary)
                    }
                } else {
                    Text("đang tính…").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}
