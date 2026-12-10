import SwiftUI

@main
struct PhoneCleanerApp: App {
    @StateObject private var cleaner = CleanerModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(cleaner)
        }
    }
}

struct ContentView: View {
    var body: some View {
        TabView {
            CleanerView()
                .tabItem { Label("Dọn dẹp", systemImage: "sparkles") }
            StorageView()
                .tabItem { Label("Dung lượng", systemImage: "chart.pie") }
            SystemView()
                .tabItem { Label("Hệ thống", systemImage: "cpu") }
            #if PRIVATE_APIS
            LabView()
                .tabItem { Label("Thử nghiệm", systemImage: "testtube.2") }
            #endif
        }
    }
}
