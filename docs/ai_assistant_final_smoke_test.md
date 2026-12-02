# EXAMPILOT – FINAL AI CONTINUITY SMOKE TEST REPORT

**Workspace:** `D:\Flutter PJ\exampilot` (branch `main`)  
**Thời điểm kiểm tra:** 2026-12-02  
**Nền tảng kiểm tra:**
- Flutter Widget & Service Smoke Test (`flutter test`) với `WebAiChatStorage` (`useWebPreview: true`, mô phỏng luồng Web Preview) và `sqflite_common_ffi` (SQLite v15, mô phỏng cơ sở dữ liệu Android).
- `flutter devices` ghi nhận 3 thiết bị khả dụng: `Windows (desktop)`, `Chrome (web)`, `Edge (web)`. Không có thiết bị/máy ảo Android nào đang kết nối.

---

## Kết quả theo từng tình huống bắt buộc

| STT | Tình huống | Kết quả | Chi tiết xác minh |
|---|---|---|---|
| 1 | **Khôi phục lịch sử hội thoại** | **PASS** | Mở `AiAssistantScreen`, gửi 3 tin nhắn liên quan (`"Mình còn việc nào chưa xong?"`, `"Mục tiêu tuần này của mình thế nào?"`, `"Lập kế hoạch ôn môn Cơ sở dữ liệu 2 buổi"`), thoát màn hình và mở lại: khôi phục đủ 6 tin nhắn theo đúng thứ tự, nội dung và vai trò; số lượng hội thoại giữ nguyên `1` (không tạo hội thoại trùng). |
| 2 | **Khôi phục Pending Proposal** | **PASS** | Tạo đề xuất chưa bấm **Xác nhận lưu lịch**, thoát và mở lại màn hình: nút **Xác nhận lưu lịch** và toàn bộ buổi học đề xuất vẫn còn; chỉnh sửa thêm 1 buổi (`"Thêm 1 buổi nữa"`) thành công; `ScheduledSessionRepository` vẫn trống (`0` bản ghi) cho đến khi người dùng xác nhận. |
| 3 | **Kiểm tra bộ nhớ ngữ cảnh** | **PASS** | Chạy đúng 4 lượt hội thoại: (1) `"Tôi muốn dành thêm thời gian cho môn Cơ sở dữ liệu."`, (2) `"Tôi thường rảnh vào buổi tối."`, (3) `"Hãy tăng thêm hai buổi cho môn đó."`, (4) `"Chuyển các buổi còn lại sang tuần sau."` → giữ đúng `subj_3` (Cơ sở dữ liệu), khung buổi tối (`>= 18:30`), tăng số buổi và dời toàn bộ sang tuần sau (`>= thứ Hai tuần kế tiếp`). Trường hợp thiếu dữ liệu (`"Tăng thời gian cho nó lên."` khi memory trống) trả `AiAssistantIntent.clarify`, không tự suy diễn. |
| 4 | **Kiểm tra thao tác người dùng** | **PASS** | Bấm **Cuộc hội thoại mới** → tạo hội thoại thứ 2 sạch; gửi tin rồi bấm **Xóa đoạn chat** → xóa sạch tin nhắn về màn hình chào; thoát và mở lại ứng dụng → trạng thái đã xóa vẫn được giữ nguyên. |

---

## Lỗi thực tế phát hiện trong lúc Smoke Test & Cách khắc phục

1. **Thiếu mẫu câu tự nhiên trong `ExamPilotAiAssistantService` (Scenario 3):**
   - **Hiện tượng:** Câu `"Tôi muốn dành thêm thời gian cho môn Cơ sở dữ liệu."` chưa kích hoạt `isPlanIntent` và `"Tôi thường rảnh vào buổi tối."` chưa được `extractMemoryFromConversation` / `wantsEvening` nhận diện cụm `"thường rảnh"`.
   - **Khắc phục:** Tại [exam_pilot_ai_assistant_service.dart](file:///d:/Flutter%20PJ/exampilot/lib/services/ai/exam_pilot_ai_assistant_service.dart):
     - Bổ sung `'thuong ranh'`, `'ranh vao buoi'` vào `isPlanIntent`, `wantsMorning`/`wantsAfternoon`/`wantsEvening` và `extractMemoryFromConversation`.
     - Bổ sung nhánh `norm.contains('danh them thoi gian') && _findMentionedSubject(lower, data.subjects) != null` để xử lý cục bộ khi có nêu rõ tên môn mà không ảnh hưởng các câu mở không nêu môn (vẫn đi qua Remote AI trong test `9E`).

---

## Kiểm tra kỹ thuật đã chạy sau khi sửa lỗi

- `dart analyze lib test`: **PASS** (0 errors, 0 warnings; 9 `info` lints).
- `flutter test test/ai_continuity_smoke_test.dart test/ai_assistant_continuity_test.dart test/flexible_scheduling_and_ai_assistant_test.dart`: **PASS (53/53 tests)**.

## Nội dung chưa kiểm tra trực tiếp trên thiết bị
- **Android thực tế / Emulator:** Chưa có thiết bị hoặc máy ảo Android kết nối (`flutter devices` chỉ có Windows/Chrome/Edge), nên chưa chạy thử thao tác chạm trực tiếp trên thiết bị Android thật (đã xác minh tầng SQLite v15 qua `sqflite_common_ffi` ở `test/ai_assistant_continuity_test.dart`).
- **Chrome Web Preview tương tác thủ công:** Chưa mở phiên trình duyệt Chrome tương tác trực tiếp (`flutter run -d chrome`); đã xác minh luồng UI + `WebAiChatStorage` qua `flutter test` ở `test/ai_continuity_smoke_test.dart`.
