#if PRIVATE_APIS
import Foundation
import Darwin

// CHỈ DÙNG CHO BẢN TEST CÁ NHÂN (Debug). Không đưa vào bản App Store.
// Mọi symbol private được nạp lúc chạy bằng dlopen/dlsym, không cần header private.
// Kết quả phụ thuộc phiên bản iOS và sandbox: có thể bị chặn hoặc trả về rỗng.

enum ProbeError: Error, CustomStringConvertible {
    case unavailable(String)
    case notFound(String)
    case denied(Int32)

    var description: String {
        switch self {
        case .unavailable(let s): return "Không nạp được: \(s)"
        case .notFound(let s): return "Không tìm thấy service \"\(s)\""
        case .denied(let kr): return "Bị chặn (kern_return \(kr))"
        }
    }
}

struct ProcInfo: Identifiable {
    let id: Int32
    let name: String
    let footprint: UInt64?   // nil nếu sandbox không cho đọc
}

enum PrivateAPI {
    // MARK: - Nạp thư viện

    private static let ioKit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW)
    private static let gestaltLib = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_NOW)
    private static let libSystem = dlopen("/usr/lib/libSystem.B.dylib", RTLD_NOW)

    private static func sym<T>(_ h: UnsafeMutableRawPointer?, _ name: String, as _: T.Type) -> T? {
        guard let h, let p = dlsym(h, name) else { return nil }
        return unsafeBitCast(p, to: T.self)
    }

    // MARK: - IOKit / IORegistry

    private typealias MatchingFn = @convention(c) (UnsafePointer<CChar>) -> UnsafeMutableRawPointer?
    private typealias GetServiceFn = @convention(c) (UInt32, UnsafeRawPointer?) -> UInt32
    private typealias CreatePropsFn = @convention(c) (UInt32, UnsafeMutablePointer<UnsafeMutableRawPointer?>, UnsafeRawPointer?, UInt32) -> Int32
    private typealias ReleaseFn = @convention(c) (UInt32) -> Int32

    /// Đọc toàn bộ property của service đầu tiên khớp tên class trong IORegistry.
    static func registryProperties(className: String) throws -> [String: Any] {
        guard let matching = sym(ioKit, "IOServiceMatching", as: MatchingFn.self),
              let getService = sym(ioKit, "IOServiceGetMatchingService", as: GetServiceFn.self),
              let createProps = sym(ioKit, "IORegistryEntryCreateCFProperties", as: CreatePropsFn.self),
              let release = sym(ioKit, "IOObjectRelease", as: ReleaseFn.self)
        else { throw ProbeError.unavailable("IOKit") }

        guard let dict = matching(className) else { throw ProbeError.notFound(className) }
        // IOServiceGetMatchingService "ăn" luôn reference của dict.
        let svc = getService(0, UnsafeRawPointer(dict))
        guard svc != 0 else { throw ProbeError.notFound(className) }
        defer { _ = release(svc) }

        var out: UnsafeMutableRawPointer?
        let kr = createProps(svc, &out, nil, 0)
        guard kr == 0, let out else { throw ProbeError.denied(kr) }
        let cf = Unmanaged<CFMutableDictionary>.fromOpaque(out).takeRetainedValue()
        return (cf as NSDictionary) as? [String: Any] ?? [:]
    }

    /// Chuyển giá trị bất kỳ thành chuỗi ngắn để hiển thị.
    static func describe(_ v: Any) -> String {
        if let d = v as? Data { return "<\(d.count) bytes> " + d.prefix(12).map { String(format: "%02x", $0) }.joined() }
        if let d = v as? [String: Any] {
            return "{" + d.keys.sorted().map { "\($0): \(describe(d[$0]!))" }.joined(separator: ", ") + "}"
        }
        if let a = v as? [Any] { return "[" + a.map(describe).joined(separator: ", ") + "]" }
        return String(describing: v)
    }

    // MARK: - Pin (AppleSmartBattery)

    static func batteryRows() -> Result<[(String, String)], ProbeError> {
        do {
            let d = try registryProperties(className: "AppleSmartBattery")
            func num(_ k: String) -> Int64? { (d[k] as? NSNumber)?.int64Value }
            var rows: [(String, String)] = []
            if let v = num("CycleCount") { rows.append(("Số lần sạc (cycle)", "\(v)")) }
            let design = num("DesignCapacity")
            let raw = num("AppleRawMaxCapacity") ?? num("NominalChargeCapacity")
            if let design { rows.append(("Dung lượng thiết kế", "\(design) mAh")) }
            if let raw { rows.append(("Dung lượng tối đa hiện tại", "\(raw) mAh")) }
            if let design, let raw, design > 0 {
                rows.append(("Sức khỏe pin ≈", String(format: "%.1f%%", Double(raw) / Double(design) * 100)))
            }
            if let v = num("CurrentCapacity") { rows.append(("Mức hiện tại", "\(v)%")) }
            if let v = num("Temperature") { rows.append(("Nhiệt độ pin", String(format: "%.1f °C", Double(v) / 100))) }
            if let v = num("Voltage") { rows.append(("Điện áp", "\(v) mV")) }
            if let v = num("InstantAmperage") { rows.append(("Dòng điện tức thời", "\(v) mA")) }
            if let v = d["IsCharging"] as? Bool { rows.append(("Đang sạc", v ? "Có" : "Không")) }
            if let v = d["ExternalConnected"] as? Bool { rows.append(("Cắm nguồn", v ? "Có" : "Không")) }
            if rows.isEmpty { rows.append(("Dữ liệu", "Đọc được service nhưng không có khóa quen thuộc. Xem tab IORegistry.")) }
            return .success(rows)
        } catch let e as ProbeError {
            return .failure(e)
        } catch {
            return .failure(.unavailable("\(error)"))
        }
    }

    // MARK: - GPU (IOAccelerator)

    static func gpuRows() -> Result<[(String, String)], ProbeError> {
        do {
            let d = try registryProperties(className: "IOAccelerator")
            guard let stats = d["PerformanceStatistics"] as? [String: Any], !stats.isEmpty else {
                return .failure(.denied(-1))
            }
            let rows = stats.keys.sorted().map { ($0, describe(stats[$0]!)) }
            return .success(rows)
        } catch let e as ProbeError {
            return .failure(e)
        } catch {
            return .failure(.unavailable("\(error)"))
        }
    }

    // MARK: - MobileGestalt

    private typealias MGFn = @convention(c) (UnsafeRawPointer) -> UnsafeMutableRawPointer?

    static func gestalt(_ key: String) -> Any? {
        guard let fn = sym(gestaltLib, "MGCopyAnswer", as: MGFn.self) else { return nil }
        let k = key as CFString
        guard let r = fn(UnsafeRawPointer(Unmanaged.passUnretained(k).toOpaque())) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(r).takeRetainedValue()
    }

    static let gestaltKeys: [(label: String, key: String)] = [
        ("Tên marketing", "marketing-name"),
        ("Mô tả", "ArtworkDeviceProductDescription"),
        ("Product type", "ProductType"),
        ("Hardware model", "HWModelStr"),
        ("Chip platform", "HardwarePlatform"),
        ("CPU architecture", "CPUArchitecture"),
        ("Model number", "ModelNumber"),
        ("Region", "RegionInfo"),
        ("Build", "BuildVersion"),
        ("Màu vỏ", "DeviceColor"),
        ("Số serial", "SerialNumber"),
        ("Wi-Fi MAC", "WifiAddress"),
        ("Bluetooth", "BluetoothAddress"),
        ("Dung lượng ổ (byte)", "DiskUsage"),
    ]

    static func gestaltRows() -> [(String, String)] {
        gestaltKeys.map { item in
            if let v = gestalt(item.key) { return (item.label, describe(v)) }
            return (item.label, "— (bị chặn hoặc không có)")
        }
    }

    // MARK: - Tiến trình

    private typealias PidRusageFn = @convention(c) (Int32, Int32, UnsafeMutableRawPointer) -> Int32

    static func processList() -> [ProcInfo] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0]
        var size = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0, size > 0 else { return [] }
        let capacity = size / MemoryLayout<kinfo_proc>.stride + 32
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: capacity)
        size = capacity * MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, UInt32(mib.count), &procs, &size, nil, 0) == 0 else { return [] }
        let n = size / MemoryLayout<kinfo_proc>.stride

        let rusage = sym(libSystem, "proc_pid_rusage", as: PidRusageFn.self)
        let buf = UnsafeMutableRawPointer.allocate(byteCount: 1024, alignment: 8)
        defer { buf.deallocate() }

        var out: [ProcInfo] = []
        for i in 0..<n {
            var comm = procs[i].kp_proc.p_comm
            let name = withUnsafePointer(to: &comm) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXCOMLEN) + 1) { String(cString: $0) }
            }
            let pid = procs[i].kp_proc.p_pid
            var fp: UInt64?
            if let rusage {
                memset(buf, 0, 1024)
                // flavor 4 = RUSAGE_INFO_V4; ri_phys_footprint nằm ở offset 72.
                if rusage(pid, 4, buf) == 0 { fp = buf.load(fromByteOffset: 72, as: UInt64.self) }
            }
            out.append(ProcInfo(id: pid, name: name, footprint: fp))
        }
        return out.sorted { ($0.footprint ?? 0, $1.name) > ($1.footprint ?? 0, $0.name) }
    }

    // MARK: - Dung lượng từng app (LSApplicationWorkspace)

    private static func kv(_ o: AnyObject, _ key: String) -> Any? {
        // Kiểm tra selector trước, vì KVC với khóa không tồn tại sẽ ném NSException (không bắt được trong Swift).
        guard o.responds(to: NSSelectorFromString(key)) else { return nil }
        return (o as? NSObject)?.value(forKey: key)
    }

    /// Thử lấy danh sách app đã cài và dung lượng. Trên iOS mới thường bị chặn (trả về rỗng).
    static func installedApps() -> Result<[AppUsage], ProbeError> {
        guard let cls = NSClassFromString("LSApplicationWorkspace") else {
            return .failure(.unavailable("LSApplicationWorkspace"))
        }
        let clsObj = cls as AnyObject
        guard let wsRef = clsObj.perform(NSSelectorFromString("defaultWorkspace")) else {
            return .failure(.unavailable("defaultWorkspace"))
        }
        let ws = wsRef.takeUnretainedValue()
        let sel = NSSelectorFromString("allInstalledApplications")
        guard ws.responds(to: sel),
              let ref = ws.perform(sel),
              let apps = ref.takeUnretainedValue() as? [AnyObject]
        else { return .failure(.unavailable("allInstalledApplications")) }
        if apps.isEmpty { return .failure(.denied(-1)) }

        let out = apps.map { app -> AppUsage in
            let bundleID = kv(app, "bundleIdentifier") as? String ?? "?"
            let name = kv(app, "localizedName") as? String ?? bundleID
            let st = (kv(app, "staticDiskUsage") as? NSNumber)?.int64Value ?? 0
            let dy = (kv(app, "dynamicDiskUsage") as? NSNumber)?.int64Value ?? 0
            return AppUsage(id: bundleID, name: name, staticBytes: st, dynamicBytes: dy)
        }
        return .success(out.sorted { $0.total > $1.total })
    }
}

extension PrivateAPI {
    /// Thử gỡ app bằng LSApplicationWorkspace. Trên máy không jailbreak thường bị iOS từ chối.
    /// Trả về true nếu đã gửi được lệnh (không có nghĩa app đã bị gỡ; hãy đọc lại danh sách để kiểm tra).
    static func uninstall(bundleID: String) -> Bool {
        guard let cls = NSClassFromString("LSApplicationWorkspace"),
              let ref = (cls as AnyObject).perform(NSSelectorFromString("defaultWorkspace"))
        else { return false }
        let ws = ref.takeUnretainedValue()
        let sel = NSSelectorFromString("uninstallApplication:withOptions:")
        guard ws.responds(to: sel) else { return false }
        _ = ws.perform(sel, with: bundleID, with: nil)
        return true
    }
}

struct AppUsage: Identifiable {
    let id: String
    let name: String
    let staticBytes: Int64    // bản thân app
    let dynamicBytes: Int64   // dữ liệu và cache của app
    var total: Int64 { staticBytes + dynamicBytes }
}
#endif
