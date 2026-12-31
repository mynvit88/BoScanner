# Cập nhật app trong ứng dụng (Android, không qua Google Play)

Lúc mở app, và mỗi khi app quay lại (tối đa 10 phút/lần), app đọc `version.json`
(link nằm trong `updateManifestUrl`, file `lib/update/updater.dart`):

| Điều kiện (build number đang cài)    | Kết quả                                         |
|--------------------------------------|-------------------------------------------------|
| `< min_version_code`                 | Popup bắt buộc, không đóng được                 |
| `< version_code`                     | Popup báo có bản mới, có nút "Để sau"           |
| `>= version_code` hoặc không có mạng | Không hiện gì                                   |

Đã bấm "Để sau" thì vẫn cập nhật được bằng nút **Kiểm tra cập nhật** ở màn hình Giới thiệu, cạnh số phiên bản.

Popup chỉ hiện ở màn hình chính, không chen ngang lúc đang quét. Link trống thì tính năng tắt.

## File trên Google Drive

- [version.json](https://drive.google.com/file/d/165egHIxKnRaHZtVYpJmoiYmQXhTKkICr/view?usp=sharing): link này nằm trong app.
- [BoScanner.apk](https://drive.google.com/file/d/1GZJBuFjJvT6zkCGh0jAGScZyE6Uo_rO8/view?usp=sharing): `apk_url` trong `version.json`.

Luôn thay nội dung bằng **Quản lý phiên bản → Tải phiên bản mới lên**. Đừng xóa rồi tải file mới:
link sẽ đổi và các app đã cài không đọc được nữa.

Bản 1.0.0+1 chưa có tính năng này, nên máy nào đang dùng phải cài tay bản mới một lần.

## Mỗi lần ra bản mới

1. Tăng build number trong `pubspec.yaml`, ví dụ `version: 1.0.1+3` (số sau dấu `+` phải tăng).
2. Build: `flutter build apk --release --target-platform android-arm,android-arm64`.
   Đừng dùng `--split-per-abi`: nó đổi build number.
3. Tải `build/app/outputs/flutter-apk/app-release.apk` lên Drive, thay cho BoScanner.apk.
4. **Sau khi APK đã lên xong**, sửa [version.json](version.json) rồi tải lên: `version_code` = build number mới,
   `version_name`, `notes`. `apk_url` giữ nguyên.
   Muốn bắt buộc mọi máy cập nhật thì đặt `min_version_code` = `version_code`.

## Lưu ý

- **Khóa ký:** APK mới phải ký cùng một khóa thì mới cài đè được. Hiện bản release vẫn ký bằng debug key
  của máy build (`~/.android/debug.keystore`). Build trên máy khác, hoặc mất file này, thì người dùng phải gỡ
  app cũ và **mất tài liệu đã quét**. Nên tạo keystore riêng và sao lưu trước khi phát app rộng rãi.
- **Google Play:** nếu đưa app lên Play thì phải bỏ tính năng này cùng quyền `REQUEST_INSTALL_PACKAGES`.
- **iPhone:** không áp dụng, iOS không cho app tự cài bản mới.
- **Thử tại chỗ:** build với `--dart-define=UPDATE_MANIFEST_URL=http://localhost:8099/version.json`
  và `adb reverse tcp:8099 tcp:8099`.
