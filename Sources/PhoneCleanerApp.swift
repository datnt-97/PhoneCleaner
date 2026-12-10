import SwiftUI

@main
struct PhoneCleanerApp: App {
    @StateObject private var cleaner = CleanerModel()
    @StateObject private var storage = StorageModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(cleaner)
                .environmentObject(storage)
        }
    }
}

struct ContentView: View {
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            HomeView(tab: $tab)
                .tabItem { Label("Trang chủ", systemImage: "house.fill") }
                .tag(0)
            CleanerView()
                .tabItem { Label("Dọn dẹp", systemImage: "sparkles") }
                .tag(1)
            StorageView()
                .tabItem { Label("Dung lượng", systemImage: "chart.pie.fill") }
                .tag(2)
            SystemView()
                .tabItem { Label("Hệ thống", systemImage: "cpu") }
                .tag(3)
            #if PRIVATE_APIS
            LabView()
                .tabItem { Label("Thử nghiệm", systemImage: "testtube.2") }
                .tag(4)
            #endif
        }
    }
}
