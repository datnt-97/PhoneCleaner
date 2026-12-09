import SwiftUI

struct SystemView: View {
    @StateObject private var m = SystemMonitor()

    var body: some View {
        NavigationStack {
            List {
                Section("RAM") {
                    HStack(spacing: 16) {
                        Gauge(value: m.memUsedFraction) {
                            Text("RAM")
                        } currentValueLabel: {
                            Text("\(Int(m.memUsedFraction * 100))%")
                        }
                        .gaugeStyle(.accessoryCircular)
                        .tint(.blue)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(mem(m.memUsed)) / \(mem(m.memTotal))").font(.headline)
                            Text("Còn trống ≈ \(mem(m.memTotal - m.memUsed))")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    LabeledContent("Active", value: mem(m.memActive))
                    LabeledContent("Inactive", value: mem(m.memInactive))
                    LabeledContent("Wired", value: mem(m.memWired))
                    LabeledContent("Compressed", value: mem(m.memCompressed))
                    LabeledContent("Free (trang trống)", value: mem(m.memFree))
                    LabeledContent("App này đang dùng", value: mem(m.appFootprint))
                }

                Section("CPU") {
                    HStack(spacing: 16) {
                        Gauge(value: m.cpuUsage) {
                            Text("CPU")
                        } currentValueLabel: {
                            Text("\(Int(m.cpuUsage * 100))%")
                        }
                        .gaugeStyle(.accessoryCircular)
                        .tint(.orange)
                        Text("\(m.cores) nhân").font(.headline)
                    }
                    LabeledContent("Nhiệt độ (mức)", value: thermalText(m.thermal))
                }

                Section("Bộ nhớ trong") {
                    ProgressView(value: m.diskUsedFraction)
                    LabeledContent("Tổng", value: file(m.diskTotal))
                    LabeledContent("Đã dùng", value: file(m.diskTotal - m.diskFree))
                    LabeledContent("Còn trống", value: file(m.diskFree))
                }

                Section("Pin") {
                    LabeledContent("Mức pin", value: m.batteryLevel < 0 ? "N/A" : "\(Int(m.batteryLevel * 100))%")
                    LabeledContent("Trạng thái", value: batteryText(m.batteryState))
                    LabeledContent("Tiết kiệm pin", value: m.lowPowerMode ? "Bật" : "Tắt")
                }

                Section("Thiết bị") {
                    LabeledContent("Model", value: m.modelIdentifier)
                    LabeledContent("Hệ điều hành", value: m.osVersion)
                    LabeledContent("Tên", value: UIDevice.current.name)
                }
            }
            .navigationTitle("Hệ thống")
        }
        .onAppear { m.start() }
        .onDisappear { m.stop() }
    }

    private func mem(_ b: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .memory)
    }
    private func file(_ b: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
    }
    private func thermalText(_ s: ProcessInfo.ThermalState) -> String {
        switch s {
        case .nominal: return "Bình thường"
        case .fair: return "Hơi ấm"
        case .serious: return "Nóng"
        case .critical: return "Rất nóng"
        @unknown default: return "?"
        }
    }
    private func batteryText(_ s: UIDevice.BatteryState) -> String {
        switch s {
        case .unplugged: return "Đang dùng pin"
        case .charging: return "Đang sạc"
        case .full: return "Đầy"
        default: return "Không rõ"
        }
    }
}
