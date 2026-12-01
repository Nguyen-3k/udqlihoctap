# EXAMPILOT AI ASSISTANT – RELAXED CONFIGURATION & CONVERSATION EXPERIENCE REPORT

## 1. Tổng quan

Báo cáo tổng hợp các thay đổi nhằm nới lỏng giới hạn sử dụng cá nhân/đồ án và cải thiện trải nghiệm hội thoại tiếng Việt, hiển thị Markdown, nhận diện số buổi học và quản lý vòng đời đề xuất cho **ExamPilot AI Assistant** mà không làm suy giảm an toàn dữ liệu hay thay đổi hành vi OCR.

---

## 2. So sánh cấu hình cũ và cấu hình mới

| Thành phần | Trước thay đổi | Sau thay đổi | Ghi chú |
| --- | --- | --- | --- |
| Quota thiết bị / ngày (`maxRequestsPerDayDevice`) | `20` | `100` | Chỉ áp dụng cho AI Assistant |
| Giới hạn theo phút (`maxRequestsPerMinuteDevice`) | `5` | `5` | Giữ nguyên chống spam vòng lặp |
| Số request song song (`maxInFlightDevice`) | `1` | `2` | Luôn release lock ở `finally` |
| Quota toàn cục / ngày (`maxRequestsPerDayGlobal`) | `200` | `500` | Dự phòng cá nhân/đồ án |
| Output token tối đa (`maxOutputTokens`) | `650` | `1200` | Trả lời tiếng Việt đầy đủ hơn |
| Server total timeout (`totalTimeoutMs`) | `20,000 ms` (20s) | `30,000 ms` (30s) | Dùng chung 1 deadline cho mọi attempt |
| Flutter client timeout (`requestTimeout`) | `30s` | `40s` | Lớn hơn server timeout 10s |
| Gemini `thinkingConfig` | `thinkingLevel: "low"` | `thinkingLevel: "low"` | Giữ nguyên |
| OCR quota & timeout | `2/ngày`, `25s` | `2/ngày`, `25s` | Không thay đổi |

### Nguồn cấu hình có hiệu lực thực tế
1. **Phía Flutter client**: [lib/services/ai/ai_assistant_config.dart](file:///c:/Flutter%20PJ/exampilot/lib/services/ai/ai_assistant_config.dart) được kiểm tra tại [lib/services/ai/ai_scope_and_token_guard.dart](file:///c:/Flutter%20PJ/exampilot/lib/services/ai/ai_scope_and_token_guard.dart) (`_activeInFlightCount`, cửa sổ 1 phút, ngưỡng ngày).
2. **Phía Supabase Edge Function**: `AI_ASSISTANT_LIMITS` trong [supabase/functions/analyze-timetable-image/ai_assistant_config.ts](file:///c:/Flutter%20PJ/exampilot/supabase/functions/analyze-timetable-image/ai_assistant_config.ts) làm fallback và bảng `ai_assistant_usage_config` trong Postgres (cập nhật qua [supabase/migrations/20261201000000_relax_ai_assistant_limits.sql](file:///c:/Flutter%20PJ/exampilot/supabase/migrations/20261201000000_relax_ai_assistant_limits.sql) — **chưa push lên Production**).

---

## 3. Các cải tiến hội thoại, lịch học & giao diện

### A. Ngữ cảnh đa lượt (Multi-turn), số buổi & dời lịch
- [lib/services/ai/exam_pilot_ai_assistant_service.dart](file:///c:/Flutter%20PJ/exampilot/lib/services/ai/exam_pilot_ai_assistant_service.dart):
  - Hỗ trợ tham chiếu ngữ cảnh từ `history`: `"môn đó"`, `"môn này"`, `"các buổi này"`, `"lịch trên"`, `"thêm N buổi"`, `"tuần sau"`, `"thay thế đề xuất"`.
  - Hỗ trợ tách số buổi yêu cầu (`"Tôi muốn học 5 buổi"`) và chuyển tiếp `requestedSessions`, `startOffsetDays` từ cả Local NLU lẫn Gemini `schedulePlanRequest`.
  - Giới hạn keyword match `'thêm '` thành `'thêm buổi'` / `thêm <số> buổi` để không bắt nhầm các câu cần Gemini phân tích ngữ nghĩa (ví dụ `"dành thêm thời gian cho môn khó nhất"`).
  - Cập nhật thông báo timeout trên server ([supabase/functions/analyze-timetable-image/index.ts](file:///c:/Flutter%20PJ/exampilot/supabase/functions/analyze-timetable-image/index.ts)): `"Trợ lý AI phản hồi quá thời gian chờ. Vui lòng thử lại sau ít phút."` (không yêu cầu người dùng viết câu hỏi ngắn hơn).
- [lib/models/smart_timetable_proposal.dart](file:///c:/Flutter%20PJ/exampilot/lib/models/smart_timetable_proposal.dart), [lib/models/study_availability_config.dart](file:///c:/Flutter%20PJ/exampilot/lib/models/study_availability_config.dart), [lib/services/smart_scheduling_engine.dart](file:///c:/Flutter%20PJ/exampilot/lib/services/smart_scheduling_engine.dart):
  - Bổ sung `requestedSessionCount` và `startOffsetDays` vào `SmartSchedulingConfig`.
  - Khi số khung giờ trống ít hơn số buổi yêu cầu, engine phân bổ tối đa các khung giờ khả dụng và phát cảnh báo rõ ràng (`"Mình tìm được X khung giờ phù hợp..."`), tuyệt đối không bịa giờ học.

### B. Vòng đời đề xuất & Hiển thị Markdown
- [lib/widgets/ai_markdown_text.dart](file:///c:/Flutter%20PJ/exampilot/lib/widgets/ai_markdown_text.dart):
  - Widget render Markdown nhẹ (không thêm dependency ngoài), hỗ trợ `**bold**`, `*italic*` / `_italic_`, heading `#`/`##`/`###`, danh sách gạch đầu dòng/đánh số và nhiều đoạn văn mà không lộ ký tự `**` thô.
- [lib/widgets/ai_proposal_card.dart](file:///c:/Flutter%20PJ/exampilot/lib/widgets/ai_proposal_card.dart) & [lib/screens/ai_assistant_screen.dart](file:///c:/Flutter%20PJ/exampilot/lib/screens/ai_assistant_screen.dart):
  - Khi có đề xuất mới, `_cancelPendingProposals()` tự động đánh dấu `isCancelled = true` cho các đề xuất cũ **chưa xác nhận**, đồng thời giữ nguyên các đề xuất đã `isConfirmed = true`.
  - `AiProposalCard` khi `isCancelled == true` hiển thị banner gọn `"Đề xuất trước đã được thay thế hoặc hủy"`.
  - Cập nhật trạng thái loading thân thiện: `"Đang phân tích yêu cầu và sắp xếp lịch học..."`.

---

## 4. Kết quả kiểm tra tự động

| Kiểm tra | Kết quả | Chi tiết |
| --- | --- | --- |
| `dart analyze lib test` | **PASS (0 errors, 0 warnings)** | Có 6 `info` lints tại `lib/services/ai/exam_pilot_ai_assistant_service.dart` |
| `flutter test test/flexible_scheduling_and_ai_assistant_test.dart` | **34/34 PASS** | Bao gồm nhóm `9F` (7 test mới cho cấu hình nới lỏng, 2 in-flight, 5 buổi & thiếu slot, multi-turn, 504/429, `AiMarkdownText`, thay thế đề xuất chưa lưu & giữ đề xuất đã lưu) |
| `flutter test test/phase6d_ai_timetable_test.dart test/phase7b_1_ai_exam_and_subject_import_test.dart test/phase7c_ai_study_plan_test.dart` | **52/52 PASS** | Xác nhận OCR & AI Study Plan không hồi quy |
| `flutter test test/g9_0_3_smart_timetable_ui_test.dart` | **7/7 PASS** | Xác nhận Smart Timetable UI & `SaveCoordinator` hoạt động bình thường |
| `flutter test test/g9_0_4_study_timer_integration_test.dart` | **4/5 PASS (1 FAIL tồn tại sẵn)** | Test case 1 fail tại `test/g9_0_4_study_timer_integration_test.dart:120` (`Null check operator used on a null value` sau `Future.delayed(50ms)` do cold-start SQLite FFI; không liên quan AI Assistant) |

---

## 5. Các hạng mục chưa thực hiện (theo ràng buộc tác vụ) & Lưu ý triển khai

1. **Chưa push migration lên Supabase Cloud**: File [supabase/migrations/20261201000000_relax_ai_assistant_limits.sql](file:///c:/Flutter%20PJ/exampilot/supabase/migrations/20261201000000_relax_ai_assistant_limits.sql) chưa được apply lên project `ExampilotAI`. Khi được phép deploy Production, cần chạy `supabase db push` (không reset `ai_assistant_usage_logs` hay `gemini_usage_config`).
2. **Chưa redeploy Edge Function `analyze-timetable-image`**: Production hiện vẫn đang ở version 10 với timeout 20s / `maxOutputTokens` 650. Cần redeploy `analyze-timetable-image` để server áp dụng timeout 30s, `maxOutputTokens` 1200 và schema mới (`requested_sessions`, `start_offset_days`).
3. **Chưa gọi Gemini Production & chưa build APK / commit Git**: Tuân thủ đúng ràng buộc không gọi Gemini Production, không build APK và không commit/push trong bước này.

### Đánh giá tác động quota & chi phí dự kiến
- Tăng `maxOutputTokens` từ `650` lên `1200` và quota thiết bị từ `20` lên `100` req/ngày phù hợp với quy mô sử dụng cá nhân/đồ án trên Gemini Flash (`thinkingLevel: "low"`), vẫn có lớp bảo vệ Scope Guard, Local NLU (0 token cho câu hỏi tra cứu & lịch cơ bản) và giới hạn `5 req/phút`, `500 req/ngày` toàn cục.

---

**READY WITH WARNINGS**
