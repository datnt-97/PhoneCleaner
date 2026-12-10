# Phone Cleaner (SwiftUI, iOS 17+)

Các tab: **Trang chủ** (tổng quan dung lượng, số có thể dọn, lối tắt), **Dọn dẹp**, **Dung lượng**, **Hệ thống**, và **Thử nghiệm** (chỉ Debug).

Chi tiết:
- **Dọn dẹp**: ảnh trùng/giống nhau (Vision feature print), screenshot, video dung lượng lớn. Xóa qua Photos framework.
- **Dung lượng**: tổng quan ổ đĩa, phân tích thư viện ảnh (ảnh, Live Photo, screenshot, video), dung lượng thư mục của app, và trình duyệt thư mục (sắp theo dung lượng, đi sâu từng cấp, vuốt để xóa; chọn thư mục từ Files hoặc nhập đường dẫn). iOS chỉ cho xem dung lượng trong sandbox của app, nên không xem được cache của app khác.
- **Hệ thống**: RAM, CPU, thermal, ổ đĩa, pin, model máy (chỉ dùng API công khai).
- **Thử nghiệm** (chỉ bản Debug): private API qua dlopen/dlsym: sức khỏe pin, cycle, nhiệt pin (IOKit AppleSmartBattery), tải GPU (IOAccelerator), MobileGestalt, danh sách tiến trình, và trình khám phá IORegistry để tự mò class/khóa mới.

## Private API
- Bật bằng cờ `PRIVATE_APIS` (có ở Debug, tắt ở Release). Nếu tạo project thủ công: Build Settings, Swift Compiler, Active Compilation Conditions, Debug thêm `PRIVATE_APIS`.
- Chỉ chạy Debug để cài lên máy cá nhân. Đừng Archive bản có cờ này để nộp App Store.
- Trên máy không jailbreak, mục nào bị sandbox chặn sẽ hiện ổ khóa cam. Dùng "Trình khám phá IORegistry" để thử tên class khác.

## Chạy trên iPhone (cần Mac + Xcode 15+)

Cách 1, dùng XcodeGen:

```bash
brew install xcodegen
cd PhoneCleaner
xcodegen generate
open PhoneCleaner.xcodeproj
```

Cách 2, tạo project thủ công:
1. Xcode, File, New, Project, iOS App (SwiftUI), tên `PhoneCleaner`, iOS 17.
2. Xóa `ContentView.swift` và file `@main` mặc định, kéo toàn bộ thư mục `Sources/` vào project.
3. Target, Info, thêm khóa `Privacy - Photo Library Usage Description` (`NSPhotoLibraryUsageDescription`).

Sau đó:
1. Target `PhoneCleaner`, Signing & Capabilities, chọn Team (Apple ID miễn phí vẫn được).
2. Cắm iPhone, bật Developer Mode (Cài đặt, Quyền riêng tư & Bảo mật), chọn máy, bấm Run.
3. Lần đầu: Cài đặt, Cài đặt chung, VPN & Quản lý thiết bị, tin cậy chứng chỉ của bạn.

## Ghi chú
- Chỉ quét 2000 ảnh mới nhất, so sánh với 40 ảnh kế tiếp theo thời gian (nhanh, đủ cho ảnh chụp liên tiếp).
- Ảnh chỉ có trên iCloud bị bỏ qua khi phân tích.
- Xóa ảnh sẽ có hộp thoại xác nhận của iOS; ảnh vào "Đã xóa gần đây".
- Chưa build thử: code được viết trên Linux, không có Xcode. Nếu gặp lỗi biên dịch, gửi nguyên văn lỗi cho tôi.

## Không có Mac: build bằng GitHub Actions rồi cài bằng Sideloadly
1. Tạo repo GitHub (nên để Public: macOS runner miễn phí không giới hạn; repo Private chỉ có khoảng 200 phút macOS mỗi tháng).
2. Đẩy toàn bộ thư mục này lên nhánh `main` (kể cả thư mục ẩn `.github`).
3. Tab Actions, chạy "Build IPA", đợi 5-10 phút, tải artifact `PhoneCleaner-ipa` (giải nén ra `PhoneCleaner.ipa`).
4. iPhone: bật Developer Mode (Cài đặt, Quyền riêng tư & Bảo mật).
5. Windows: cài iTunes và iCloud bản tải từ apple.com (không phải bản Microsoft Store), rồi cài Sideloadly. Cắm iPhone, kéo file IPA vào Sideloadly, nhập Apple ID, bấm Start.
6. iPhone: Cài đặt, Cài đặt chung, VPN & Quản lý thiết bị, tin cậy Apple ID của bạn.
Apple ID miễn phí: app hết hạn sau 7 ngày (cài lại IPA là xong), tối đa 3 app sideload cùng lúc.

## Tối ưu tốc độ
- Feature print của ảnh và dung lượng từng ảnh được cache trên đĩa (Library/Caches), lần quét sau gần như tức thì.
- Quét ảnh chạy song song (6 ảnh cùng lúc), dùng ảnh thu nhỏ 160px chế độ nhanh.
- Tính dung lượng thư viện chạy trên mọi nhân CPU.
- Trang chủ và tab Dung lượng dùng chung kết quả, không quét hai lần.

## Quản lý app
iOS không cho app thường liệt kê hay xóa app khác. Màn hình Ứng dụng dẫn tới Cài đặt, Dung lượng iPhone. Bản Debug có thêm thử nghiệm đọc dung lượng và gỡ app bằng private API (thường bị chặn).
