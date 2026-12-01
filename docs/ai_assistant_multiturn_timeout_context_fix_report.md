# EXAMPILOT – FIX AI ASSISTANT MULTI-TURN TIMEOUT & CONTEXT FAILURE REPORT

Ngày thực hiện: 2026-12-01  
Nhánh làm việc: `main` (`C:\Flutter PJ\exampilot`)

---

## 1. Nguyên nhân gốc (Root Cause)

1. **Local NLU bỏ sót câu bổ sung thông tin có tên môn tường minh**:
   - Khi người dùng nhắn `"Tôi đang yếu môn Cơ sở dữ liệu."`, `_tryHandleLocalQa` và `_tryHandleStudyPlanIntent` trong [exam_pilot_ai_assistant_service.dart](file:///c:/Flutter%20PJ/exampilot/lib/services/ai/exam_pilot_ai_assistant_service.dart) chỉ kiểm tra cụm tham chiếu `"môn này"` / `"môn đó"` mà chưa bắt mẫu `"đang yếu môn <Tên môn>"` / `"yếu môn <Tên môn>"`.
   - Do đó câu nói rơi xuống `_callRemoteAssistant` (gọi Supabase Edge Function -> Gemini).
2. **Thông báo lỗi timeout cũ từ Edge Function v10 bị Flutter lặp lại nguyên văn**:
   - Production Supabase (`ExampilotAI`, Edge Function `analyze-timetable-image` version 10) đang chạy timeout 20s với thông báo cũ `"Trợ lý AI phản hồi quá thời gian chờ. Vui lòng thử lại với câu hỏi ngắn gọn hơn."`.
   - Trong `_mapRemoteErrorMessage` ([exam_pilot_ai_assistant_service.dart](file:///c:/Flutter%20PJ/exampilot/lib/services/ai/exam_pilot_ai_assistant_service.dart)), Flutter kiểm tra `if (serverMessage != null) return serverMessage;` **trước** `switch (errorCode)`, nên khi server trả `HTTP 504` (`errorCode: "TIMEOUT"`), Flutter hiển thị nguyên văn câu `"Vui lòng thử lại với câu hỏi ngắn gọn hơn."`.
3. **Bắt nhầm intent khoảng bận ở lượt chuyển tuần sau**:
   - Trong câu `"Tuần này tôi bận, chuyển những buổi còn lại sang tuần sau."`, `_tryHandleBusyBlockIntent` bắt từ `"bận"` trước `_tryHandleStudyPlanIntent`, dẫn đến hỏi lại giờ bận thay vì dời lịch sang tuần sau.
4. **Thiếu chuẩn hóa số đếm tiếng Việt & kế thừa khung giờ qua nhiều lượt**:
   - `"Thêm hai buổi nữa."` dùng chữ `"hai"` thay vì số `"2"`, và `"Tăng thời gian ôn môn đó..."` / `"Thêm hai buổi nữa."` chưa tự kế thừa khung giờ `"chỉ rảnh vào buổi tối"` từ các lượt trước trong `history`.

---

## 2. Tính nhất quán của kế hoạch hiện tại

- Hai công việc trong ảnh đề xuất (`Ôn tập chương 3 Đạo hàm` thuộc môn `Toán cao cấp` - `subj_1`, và `Thực hành viết câu lệnh SQL JOIN` thuộc môn `Cơ sở dữ liệu` - `subj_3`) là dữ liệu mẫu hợp lệ trong `TaskRepository._initWebPreviewTasks()`, không phải nội dung AI tự bịa.
- Khi người dùng nói `"Tôi đang yếu môn Cơ sở dữ liệu."`, hệ thống xác định đúng môn `Cơ sở dữ liệu` (`subj_3`), ưu tiên tạo/cập nhật đề xuất cho môn này mà **không** chỉnh sửa, xóa hay làm ảnh hưởng công việc `Ôn tập chương 3 Đạo hàm` và **không** tự lưu vào DB trước khi người dùng xác nhận.

---

## 3. Các file đã sửa & Cách khắc phục

1. [lib/services/ai/exam_pilot_ai_assistant_service.dart](file:///c:/Flutter%20PJ/exampilot/lib/services/ai/exam_pilot_ai_assistant_service.dart):
   - Bổ sung nhận diện local cho 6 loại hội thoại: thông tin bổ sung (`"đang yếu môn..."`, `"cải thiện kết quả học tập trong 2 tuần tới"`), điều chỉnh (`"tăng thời gian..."`, `"chỉ rảnh vào buổi tối/sáng/chiều"`), tạo mới, tư vấn, tiếp tục kế hoạch (`"thêm hai buổi nữa"`, `"chuyển những buổi còn lại sang tuần sau"`), và thay đổi mục tiêu (`"thôi, tôi muốn tập trung vào môn khác"` -> hỏi rõ môn mới).
   - Thêm `_replaceVietnameseNumberWords` để hiểu `"hai buổi"`, `"ba buổi"`, v.v.
   - Thêm `_inferPeriodFromHistory` để kế thừa khung giờ ưu tiên (`buổi tối`/`sáng`/`chiều`) xuyên suốt các lượt sau.
   - Sửa `_tryHandleBusyBlockIntent` không chặn nhầm câu dời lịch sang tuần sau khi không có khung giờ bận cụ thể.
   - Sửa `_mapRemoteErrorMessage` để ưu tiên ánh xạ theo `errorCode` (`TIMEOUT`, `RATE_LIMITED`, `UPSTREAM_UNAVAILABLE`, `INVALID_RESPONSE`), không bao giờ hiển thị lại thông báo cũ `"ngắn gọn hơn"`.
2. [lib/screens/ai_assistant_screen.dart](file:///c:/Flutter%20PJ/exampilot/lib/screens/ai_assistant_screen.dart):
   - Bọc `_sendText` trong `try { ... } finally { ... }` đảm bảo luôn giải phóng `_isSending`, giữ nguyên toàn bộ hội thoại & đề xuất trước đó khi có lỗi.
   - Bổ sung nút **Thử lại** (`_retryFromErrorBubble`) ngay trên bong bóng lỗi để người dùng gửi lại ngay mà không phải nhập lại câu hỏi.
3. [test/flexible_scheduling_and_ai_assistant_test.dart](file:///c:/Flutter%20PJ/exampilot/test/flexible_scheduling_and_ai_assistant_test.dart):
   - Bổ sung nhóm `9H` kiểm tra đầy đủ chuỗi 6 lượt hội thoại, lỗi `504` legacy có chuỗi `"ngắn gọn hơn"`, đổi ý định (`"Thôi, tôi muốn tập trung vào môn khác."`), giữ nguyên đề xuất cũ khi lỗi và nút **Thử lại** trên `AiAssistantScreen`.

---

## 4. Kết quả kiểm thử

| Kiểm tra | Kết quả | Chi tiết |
| --- | --- | --- |
| `dart analyze lib test` | **PASS** | 0 errors, 0 warnings (7 `info` lints) |
| `flutter test test/flexible_scheduling_and_ai_assistant_test.dart` | **PASS (45/45)** | Bao gồm nhóm `9H` (chuỗi 6 lượt, error mapping, nút Thử lại) |
| `flutter test test/subject_task_auto_creation_and_overdue_test.dart` | **PASS (6/6)** | Auto-create Subject/Task & Overdue Center |
| `flutter test test/g9_0_2_scheduling_engine_test.dart` | **PASS (16/16)** | High-Utilization & Scheduling Engine |
| `flutter test test/g9_0_3_smart_timetable_ui_test.dart` | **PASS (7/7)** | Smart Timetable UI & `SaveCoordinator` |
| `flutter test test/g9_0_4_study_timer_integration_test.dart` | **PASS (5/5)** | Study Timer integration |

---

## 5. Tuân thủ giới hạn

- Chỉ sửa code Flutter local và kiểm thử; không deploy Supabase, không chạy migration Production, không gọi Gemini Production, không thay đổi OCR, không xuất APK và không commit/push Git.
