# CarEdit — bản riêng của anh Vũ (fork an toàn)

- Nguồn gốc: TrollStoreX/CarEdit, commit `9a5befdb51657696ee8de0bee7625855a2d86d1f`
  (2026-12-30, v1.8.35 build 58). Giấy phép GPL-3.0, giữ nguyên LICENSE và credit.
- Bundle ID riêng: `com.vu.caredit` (build 59) — cài riêng, tốn một slot ký.
- KHÔNG tự merge upstream. Mọi bản cập nhật từ repo gốc phải qua kiểm tra dưới đây
  và anh Vũ gật đầu mới chép vào.

## Thay đổi của bản riêng (2026-12-30)

1. Bỏ hẳn AI qua mạng: xoá `Core/AISettings.swift` và `Views/AppSettingsView.swift`
   (tab Cài đặt), bỏ nút "AI 生成深色图标". Không còn API key, không gửi ảnh đi đâu.
   Icon tối tạo hoàn toàn trên máy: `DarkIconComposer` dùng Vision
   `VNGenerateForegroundInstanceMaskRequest` (iOS 17+), dự phòng flood-fill góc ảnh.
2. Bỏ link/kênh Telegram (`t.me/iOS_TrollStore`) ở SettingsView và LibraryView.
3. Đổi bundle ID + UTType sang `com.vu.caredit(.car)`.
4. Tiếng Việt: `vi.lproj` đủ 341/341 chuỗi, khớp tập khóa với en/zh-Hans;
   đã sửa 2 chuỗi còn nhắc AI qua mạng.

## Kiểm tra mạng/telemetry (2026-12-30)

- Code app (Swift): sau khi bỏ AI, không còn `URLSession` nào. Link còn lại chỉ là
  trang GitHub credit giấy phép trong tab Giới thiệu (mở khi anh chạm).
- Vendor/Terminus (không sửa engine): `libgrabkernel2` tra firmware ở
  `api.appledb.dev` và `api.ipsw.me` khi cần tải kernelcache — gửi model + build
  của máy, không gửi dữ liệu cá nhân. Đây là endpoint duy nhất còn lại.
- Không thấy analytics/telemetry/crash-reporting trong mã nguồn.

## Checklist kiểm tra upstream trước mỗi lần chép bản mới

1. Xem diff toàn bộ từ commit đã kiểm tra gần nhất; ghi lại commit mới.
2. Quét endpoint mạng mới: `grep -rnE "https?://|URLSession|NWConnection" CarEdit Vendor`
   — endpoint lạ = dừng, báo anh Vũ.
3. Quét quyền mới trong Info.plist (camera, mic, vị trí, danh bạ...) và entitlement.
4. Kiểm tra file nhị phân/blob mới, script build mới trong workflow/codemagic.yaml.
5. Kiểm tra thay đổi ở Vendor/Terminus tách riêng — engine exploit, đọc kỹ hơn.
6. Chỉ chép phần đã kiểm tra; giữ nguyên các thay đổi bản riêng ở trên
   (không AI mạng, không Telegram, bundle `com.vu.caredit`).
7. Build xong ghi size + MD5, nhãn "chưa test máy thật" tới khi anh cài thử.
