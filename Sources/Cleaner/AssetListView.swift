import SwiftUI
import Photos

struct AssetListView: View {
    let kind: CleanKind
    @EnvironmentObject var model: CleanerModel
    @State private var selected = Set<String>()
    @State private var didPreselect = false
    @State private var confirmDelete = false

    private var groups: [AssetGroup] { model.groups(for: kind) }
    private var allAssets: [PHAsset] { groups.flatMap(\.assets) }
    private var selectedAssets: [PHAsset] { allAssets.filter { selected.contains($0.localIdentifier) } }

    var body: some View {
        Group {
            if groups.isEmpty {
                ContentUnavailableView("Không có gì để dọn", systemImage: "checkmark.circle")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 20) {
                        if kind == .duplicates {
                            Text("Ảnh đầu mỗi nhóm được giữ lại. Các ảnh còn lại đã được chọn sẵn để xóa. Bấm vào ảnh để đổi.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        ForEach(Array(groups.enumerated()), id: \.element.id) { idx, g in
                            VStack(alignment: .leading, spacing: 6) {
                                if kind == .duplicates {
                                    Text("Nhóm \(idx + 1) · \(g.assets.count) ảnh")
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 4)], spacing: 4) {
                                    ForEach(g.assets, id: \.localIdentifier) { a in
                                        cell(a, keep: kind == .duplicates && a.localIdentifier == g.assets.first?.localIdentifier)
                                    }
                                }
                            }
                        }
                    }
                    .padding(8)
                }
            }
        }
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if kind == .duplicates {
                        Button("Tự chọn (giữ ảnh đầu mỗi nhóm)") { autoSelect() }
                    }
                    Button("Chọn tất cả") { selected = Set(allAssets.map(\.localIdentifier)) }
                    Button("Bỏ chọn") { selected.removeAll() }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !selected.isEmpty {
                Button(role: .destructive) { confirmDelete = true } label: {
                    Label(deleteLabel, systemImage: "trash").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.large)
                .padding()
                .background(.bar)
            }
        }
        .confirmationDialog("Xóa \(selected.count) mục đã chọn?",
                            isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Xóa", role: .destructive) {
                let items = selectedAssets
                Task {
                    if await model.delete(items) {
                        selected.subtract(items.map(\.localIdentifier))
                    }
                }
            }
        } message: {
            Text("Mục bị xóa sẽ nằm trong \"Đã xóa gần đây\" 30 ngày.")
        }
        .task {
            if kind == .duplicates && !didPreselect {
                autoSelect()
                didPreselect = true
            }
        }
    }

    private var deleteLabel: String {
        let bytes = selectedAssets.reduce(Int64(0)) { $0 + AssetSize.of($1) }
        return "Xóa \(selected.count) mục · \(sizeString(bytes))"
    }

    private func autoSelect() {
        var s = Set<String>()
        for g in groups { for a in g.assets.dropFirst() { s.insert(a.localIdentifier) } }
        selected = s
    }

    private func cell(_ a: PHAsset, keep: Bool) -> some View {
        let isOn = selected.contains(a.localIdentifier)
        return AssetThumbnail(asset: a)
            .overlay(alignment: .topTrailing) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isOn ? Color.white : Color.white.opacity(0.8), isOn ? Color.red : Color.clear)
                    .shadow(radius: 2)
                    .padding(6)
            }
            .overlay(alignment: .topLeading) {
                if keep {
                    Text("GIỮ").font(.caption2.bold())
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.green, in: Capsule())
                        .foregroundStyle(.white)
                        .padding(5)
                }
            }
            .overlay(alignment: .bottomLeading) {
                Text(sizeString(AssetSize.of(a)))
                    .font(.caption2.bold())
                    .padding(3)
                    .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(.white)
                    .padding(4)
            }
            .opacity(isOn ? 0.75 : 1)
            .contentShape(Rectangle())
            .onTapGesture {
                if isOn { selected.remove(a.localIdentifier) } else { selected.insert(a.localIdentifier) }
            }
    }
}

struct AssetThumbnail: View {
    let asset: PHAsset
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.gray.opacity(0.2)
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .task { image = await CleanerModel.thumbnail(asset, side: 300) }
    }
}
