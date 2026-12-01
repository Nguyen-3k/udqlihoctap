# EXAMPILOT – AI ASSISTANT FREEDOM EXPANSION REPORT

Ngày thực hiện: 2026-12-01  
Nhánh làm việc: `main` (`C:\Flutter PJ\exampilot`)

---

## 1. Những giới hạn cũ đã phát hiện

1. **Scope Guard chặn oan câu tự nhiên & không dấu**: `AiScopeAndTokenGuard.isOutOfScope` trước đây có quy tắc `if (text.length >= 12) return true;` cho mọi câu không khớp từ khóa whitelist có dấu, khiến câu tiếng Việt không dấu (`"toi muon on mon giai tich..."`), câu hỏi phương pháp học (`"Phương pháp Pomodoro..."`), hoặc câu ngắn tự nhiên bị từ chối oan.
2. **Blacklist chặn nhầm từ khóa môn học**: `_outOfScopePatterns` trước đây chứa `python`, `javascript`, `html`, `css`, `sql query`, có thể chặn nhầm sinh viên ngành CNTT hỏi về môn học của mình.
3. **System Prompt quá gò bó**: `AI_ASSISTANT_SYSTEM_PROMPT` yêu cầu `"CHỈ hỗ trợ..."`, dễ khiến Gemini trả lời khuôn mẫu hoặc hỏi vặn lại khi thiếu chi tiết không quan trọng.
4. **Local NLU phụ thuộc dấu tiếng Việt & thiếu biến thể hội thoại**: Chỉ so khớp chuỗi có dấu, chưa xử lý `"vài buổi"`, `"làm lại đi"`, `"bớt N buổi"`, `"tối nay tôi rảnh, xếp lịch cho tôi"`, `"môn này tôi yếu lắm"`, hay hỏi lại khi gặp yêu cầu mơ hồ `"chuyển một buổi sang tối"`.
5. **Context Window hạn chế**: `recentTurnsToKeep = 6`, `maxHistoryTokens = 1200`, `maxInputTokens = 4000` (Edge Function cắt `history.slice(-8)`).

---

## 2. Những giới hạn đã nới lỏng & Khả năng mới của AI

### Cấu hình đồng bộ giữa Flutter & Edge Function
| Tham số | Trước | Sau |
| --- | --- | --- |
| `maxInputTokens` | `4000` | `5000` |
| `recentTurnsToKeep` (Flutter) / `history.slice` (Edge) | `6` / `8` | `10` / `10` |
| `maxHistoryTokens` | `1200` | `1800` |
| `maxOutputTokens` | `1200` | `1200` |
| `maxRequestsPerDayDevice` / `min` / `inFlight` / `global` | `100` / `5` / `2` / `500` | `100` / `5` / `2` / `500` |
| Timeout (Server / Client) | `30s` / `40s` | `30s` / `40s` |

### Khả năng mới
- **Hiểu câu tự nhiên, không dấu, thiếu chủ ngữ & nhiều ý định**:
  - Hỗ trợ tiếng Việt không dấu qua `_stripDiacritics` (tách riêng khỏi `normalizeSubjectKey` để không làm sai ký tự `y`/`i` trong động từ/trạng từ như `ngày`, `này`, `chuyển`, `yếu`).
  - Xử lý `"Tối nay tôi rảnh, xếp lịch cho tôi"`, `"Sắp xếp giúp tôi vài buổi..."` (mặc định 3 buổi), `"Không thích lịch này, làm lại đi"`, `"Bớt N buổi"`, `"Tuần tới học nhiều hơn một chút"`, `"Môn này tôi yếu lắm"`.
- **Tư vấn học tập tự do**: Câu hỏi về phương pháp học (Pomodoro, Active Recall, quản lý thời gian, kiến thức môn học) không còn bị Scope Guard chặn; AI có thể kết hợp vừa tư vấn vừa đề xuất lịch học trong cùng một lượt.
- **Làm rõ thông minh khi có rủi ro sửa nhầm**: Với yêu cầu mơ hồ như `"Chuyển một buổi sang tối"` khi lịch đề xuất có >= 2 buổi, AI hỏi lại rõ ràng (`AiAssistantIntent.clarify`) thay vì tự đoán sai buổi.

---

## 3. Những giới hạn an toàn vẫn giữ

- **Không tự ý ghi dữ liệu**: Mọi tạo mới `Subject`, `StudyTask`, `ScheduledStudySession` hoặc `PersonalTimeBlock` vẫn là bản nháp, chỉ lưu khi người dùng bấm xác nhận qua `SmartTimetableSaveCoordinator`.
- **Không phá vỡ dữ liệu nền**: Sử dụng duy nhất `SmartSchedulingEngine` (High-Utilization Scheduling), không tự hoàn thành task, không tự sửa deadline, không tạo thời gian học giả, không đè lịch cố định/lịch thi/phiên đã xác nhận.
- **Chống lạm dụng & giữ nguyên OCR**: Giữ giới hạn `5 req/phút`, `2` in-flight (luôn release ở `finally`), `800` ký tự/tin nhắn, từ chối nội dung gian lận/cá độ/chính trị/kinh dị, và giữ nguyên hoàn toàn luồng OCR (`2/ngày`, `25s`).

---

## 4. Các file đã sửa

- [lib/services/ai/ai_assistant_config.dart](file:///c:/Flutter%20PJ/exampilot/lib/services/ai/ai_assistant_config.dart): Nâng `maxInputTokens = 5000`, `recentTurnsToKeep = 10`.
- [lib/services/ai/ai_scope_and_token_guard.dart](file:///c:/Flutter%20PJ/exampilot/lib/services/ai/ai_scope_and_token_guard.dart): Bỏ quy tắc `text.length >= 12`, tinh chỉnh `_outOfScopePatterns`, nâng `maxHistoryTokens = 1800`, làm tự nhiên câu từ chối ngoài phạm vi.
- [lib/services/ai/exam_pilot_ai_assistant_service.dart](file:///c:/Flutter%20PJ/exampilot/lib/services/ai/exam_pilot_ai_assistant_service.dart): Bổ sung `_stripDiacritics`, mở rộng NLU không dấu & đa lượt (`vài buổi`, `làm lại`, `bớt buổi`, `chuyển một buổi` clarify, `môn này tôi yếu lắm`), sửa regex trích tên môn khi có dấu chấm cuối câu.
- [supabase/functions/analyze-timetable-image/ai_assistant_config.ts](file:///c:/Flutter%20PJ/exampilot/supabase/functions/analyze-timetable-image/ai_assistant_config.ts): Đồng bộ `maxInputTokens: 5000`, `history.slice(-10)`, và nâng cấp `AI_ASSISTANT_SYSTEM_PROMPT`.
- [test/flexible_scheduling_and_ai_assistant_test.dart](file:///c:/Flutter%20PJ/exampilot/test/flexible_scheduling_and_ai_assistant_test.dart): Bổ sung nhóm `9G` (8 test cases phủ 10 tình huống kiểm thử tự do hóa AI).

---

## 5. Kết quả kiểm thử

| Kiểm tra | Kết quả | Chi tiết |
| --- | --- | --- |
| `dart analyze lib test` | **PASS** | 0 errors, 0 warnings (7 `info` lints) |
| `flutter test test/flexible_scheduling_and_ai_assistant_test.dart` | **PASS (42/42)** | Gồm nhóm `9G` phủ đủ 10 tình huống mới |
| `flutter test test/subject_task_auto_creation_and_overdue_test.dart` | **PASS (6/6)** | Auto-create Subject/Task & Overdue Center |
| `flutter test test/g9_0_2_scheduling_engine_test.dart` | **PASS (16/16)** | High-Utilization & Scheduling Engine |
| `flutter test test/g9_0_3_smart_timetable_ui_test.dart` | **PASS (7/7)** | Smart Timetable UI & `SaveCoordinator` |
| `flutter test test/g9_0_4_study_timer_integration_test.dart` | **PASS (5/5)** | Study Timer integration |

---

## 6. Cấu hình cần triển khai Production (khi được duyệt)

1. Push migration [20261201000000_relax_ai_assistant_limits.sql](file:///c:/Flutter%20PJ/exampilot/supabase/migrations/20261201000000_relax_ai_assistant_limits.sql) (nếu muốn tăng thêm `max_input_tokens = 5000` trên bảng `ai_assistant_usage_config`, có thể cập nhật thêm dòng đó trước khi push).
2. Redeploy Edge Function `analyze-timetable-image` để áp dụng `AI_ASSISTANT_SYSTEM_PROMPT` mới, `maxInputTokens: 5000`, `history.slice(-10)` và schema `requested_sessions`/`start_offset_days`.
