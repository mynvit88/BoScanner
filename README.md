# BoScanner

App Flutter quét tài liệu cho Android và iOS. Toàn bộ xử lý ảnh chạy trên máy, không gửi dữ liệu đi đâu.

## Tính năng

- **Quét**: viền giấy hiện trực tiếp trên camera, tự nhận 4 góc, cắt và nắn phẳng. Có thể kéo góc/cạnh bằng tay với kính lúp.
- **Chọn ảnh từ máy**: tự tìm trang văn bản và chỉ giữ lại phần trang. Ảnh đơn không tìm thấy viền thì mở màn hình cắt tay.
- **Tự động chụp**: bật trong màn hình camera. Máy chụp khi trang nằm trọn trong khung, thẳng góc, đứng yên và rõ nét, rồi cho xem lại để dùng hoặc chụp lại.
- **Tự động cắt**: nút trong màn hình trang tìm lại mép và góc giấy (kể cả góc gấp), cắt sát, nắn thẳng rồi căn theo dòng chữ và đường kẻ; có Hoàn tác.
- **Chế độ**: đơn trang, nhiều trang, sách (tự tách trang trái/phải theo gáy), thẻ ID (hai mặt trên một tờ A4, đúng kích thước thật).
- **Bộ lọc**: Gốc (mặc định), Magic Color, Làm sáng, Xám, Đen trắng. Ảnh gốc luôn được giữ nên chỉnh lại lúc nào cũng được.
- **Tài liệu**: thêm, xóa, kéo thả sắp xếp trang; gộp nhiều tài liệu thành một.
- **Chia sẻ nhanh**: gửi ngay file PDF A4 chất lượng cao từ trong tài liệu hoặc từ màn hình chính; nhấn giữ để chọn nhiều tài liệu, mỗi tài liệu một file. Trên Android, Zalo đứng đầu bảng chia sẻ.
- **Đặt tên trước khi gửi**: tài liệu còn tên tự động được gợi ý tên như "Hóa đơn 31-12-2026".
- **Xuất**: PDF (A4, Letter, vừa khít) hoặc JPG; lưu hoặc chia sẻ.
- **Quản lý**: thư mục lồng nhau, tìm kiếm, sắp xếp, chuyển thư mục.

## Cập nhật app

Bản Android tự báo khi có phiên bản mới, tải và cài ngay trong app. Cách phát hành: [docs/app-update.md](docs/app-update.md).

## Chạy

```sh
flutter pub get
flutter test
flutter run
```

Cần CMake và Ninja (`brew install cmake ninja`). Lần build đầu trên mỗi nền tảng mất vài phút vì OpenCV được biên dịch từ mã nguồn; các lần sau dùng cache.

`SAMPLES_OUT=/thu/muc flutter test` giữ lại ảnh kết quả của test để xem bằng mắt.

## Cấu trúc

| Thư mục | Nội dung |
| --- | --- |
| `lib/imaging` | Nhận diện trang, nắn phối cảnh, bộ lọc, tách sách, ghép thẻ ID (OpenCV, chạy trong isolate) |
| `lib/data` | Kho tài liệu: file ảnh và `index.json` có bản dự phòng |
| `lib/export` | Tạo PDF và JPG |
| `lib/ui` | Các màn hình |

## Icon

Icon được vẽ bằng code trong `tool/make_icons.swift`. Sửa màu hay hình rồi chạy `swift tool/make_icons.swift` để xuất lại mọi kích thước cho Android, iOS và Google Play (`assets/store/icon_512.png`).
