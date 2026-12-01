# EXAMPILOT AI ASSISTANT – FINAL AUDIT BEFORE PRODUCTION DEPLOYMENT

Ngày kiểm toán: 2026-12-01  
Nhánh làm việc: `main` (`C:\Flutter PJ\exampilot`)  
Tham chiếu trước đó: [ai_assistant_relaxed_configuration_report.md](file:///c:/Flutter%20PJ/exampilot/docs/ai_assistant_relaxed_configuration_report.md)

---

## 1. Xử lý lỗi G9.0.4 (`test/g9_0_4_study_timer_integration_test.dart`)

### Nguyên nhân chính xác
- Trong test `1 & 2` tại [test/g9_0_4_study_timer_integration_test.dart](file:///c:/Flutter%20PJ/exampilot/test/g9_0_4_study_timer_integration_test.dart), sau khi tap `timer_start_button`, `StudyTimerScreen._handleStartSession()` ([lib/screens/study_timer_screen.dart#L212-L261](file:///c:/Flutter%20PJ/exampilot/lib/screens/study_timer_screen.dart#L212-L261)) gọi bất đồng bộ `widget.timerEngine.startSession(...)`, thực hiện `INSERT` vào SQLite qua `sqflite_common_ffi` (chạy trên worker isolate riêng).
- Test trước đó chỉ chờ cố định `Future<void>.delayed(const Duration(milliseconds: 50))` rồi ép `timerEngine.activeSession!`. Khi FFI cold-start hoặc máy bận khiến `INSERT` mất hơn `50 ms`, `activeSession` vẫn đang `null` tại dòng 120 và gây `Null check operator used on a null value`.

### Khắc phục & Xác minh
- Thay `Future<void>.delayed(const Duration(milliseconds: 50))` trong [test/g9_0_4_study_timer_integration_test.dart#L111-L120](file:///c:/Flutter%20PJ/exampilot/test/g9_0_4_study_timer_integration_test.dart#L111-L120) bằng vòng chờ theo điều kiện (`while (timerEngine.activeSession == null && DateTime.now().isBefore(deadline))` với bước `20 ms`, timeout tối đa `5s`), **không sửa logic Study Timer production**.
- Chạy lại riêng `flutter test test/g9_0_4_study_timer_integration_test.dart` **3 lần liên tiếp**:
  - Lần 1: **5/5 PASS**
  - Lần 2: **5/5 PASS**
  - Lần 3: **5/5 PASS**

---

## 2. Audit số buổi học được yêu cầu

Đã đối chiếu xuyên suốt từ Edge Function tới Flutter scheduling engine:

| Tầng xử lý | File & Vị trí | Kết quả kiểm tra |
| --- | --- | --- |
| Gemini JSON Schema | [ai_assistant_config.ts#L65-L81](file:///c:/Flutter%20PJ/exampilot/supabase/functions/analyze-timetable-image/ai_assistant_config.ts#L65-L81) | Có `requested_sessions` (`INTEGER`) và `start_offset_days` (`INTEGER`) trong `schedule_plan_request` |
| Edge Function Normalizer | [ai_assistant_config.ts#L147-L171](file:///c:/Flutter%20PJ/exampilot/supabase/functions/analyze-timetable-image/ai_assistant_config.ts#L147-L171) | Map `requested_sessions` -> `requestedSessions`, `start_offset_days` -> `startOffsetDays` (default `0`) |
| Flutter Decoder & Service | [exam_pilot_ai_assistant_service.dart#L1025-L1068](file:///c:/Flutter%20PJ/exampilot/lib/services/ai/exam_pilot_ai_assistant_service.dart#L1025-L1068) | Đọc `requestedSessions` & `startOffsetDays` từ `schedulePlanRequest` và truyền vào `toSchedulingConfig(...)` |
| Local NLU & Multi-turn | [exam_pilot_ai_assistant_service.dart#L711-L901](file:///c:/Flutter%20PJ/exampilot/lib/services/ai/exam_pilot_ai_assistant_service.dart#L711-L901) | `"Tôi muốn học 5 buổi."` -> `requestedSessions = 5`; `"Tạo thêm 2 buổi nữa."` -> `baseCount + 2` lấy từ proposal gần nhất chưa bị hủy; `"Tạo kế hoạch 5 buổi từ tuần sau."` -> `requestedSessions = 5`, `startOffsetDays = (8 - now.weekday).clamp(1, 7)` |
| Scheduling Engine | [smart_scheduling_engine.dart#L228-L296](file:///c:/Flutter%20PJ/exampilot/lib/services/smart_scheduling_engine.dart#L228-L296) | Không có giới hạn cứng 2 buổi; dừng ngay khi `proposedSessions.length >= config.requestedSessionCount!`; tôn trọng `allowedWeekdays`, `studyWindows`, `personalTimeBlocks`, `confirmedSessions`, không tự lưu DB; nếu thiếu khung giờ trống thì trả tối đa khung giờ hợp lệ kèm cảnh báo rõ |

---

## 3. Audit Proposal Lifecycle & An toàn dữ liệu

- **Thay thế proposal cũ chưa xác nhận**: [ai_assistant_screen.dart#L96-L112](file:///c:/Flutter%20PJ/exampilot/lib/screens/ai_assistant_screen.dart#L96-L112) gọi `_cancelPendingProposals()` chỉ đánh dấu `isCancelled = true` khi `m.proposal != null && !m.isConfirmed && !m.isCancelled`.
- **Thẻ đã hủy không còn tương tác đầy đủ**: [ai_proposal_card.dart#L35-L65](file:///c:/Flutter%20PJ/exampilot/lib/widgets/ai_proposal_card.dart#L35-L65) hiển thị banner 1 dòng `"Đề xuất trước đã được thay thế hoặc hủy"`, không có nút sửa/xóa/lưu.
- **Proposal đã xác nhận giữ nguyên**: `_cancelPendingProposals()` bỏ qua mọi message có `isConfirmed == true`.
- **Proposal stale không thể lưu**: `_confirmProposal()` ([ai_assistant_screen.dart#L235-L260](file:///c:/Flutter%20PJ/exampilot/lib/screens/ai_assistant_screen.dart#L235-L260)) chặn sớm nếu `msg.isConfirmed || msg.isCancelled`, và truyền `replaceExistingSmartPlanned: false` nên không xóa confirmed sessions hay sửa deadline tự động.
- **SaveCoordinator revalidation**: `_handleConfirmSmartTimetable` ([app_shell.dart#L784-L814](file:///c:/Flutter%20PJ/exampilot/lib/screens/app_shell.dart#L784-L814)) gọi `_smartTimetableSaveCoordinator.confirmAndSave(...)` với `loadFreshContext` để nạp lại toàn bộ task, lịch cố định, occurrences, confirmed sessions, study sessions và personal time blocks mới nhất trước khi ghi DB.

---

## 4. Audit Quota, Timeout, OCR Invariance & Migration

| Tham số | Flutter (`AiAssistantConfig`) | Edge Function (`AI_ASSISTANT_LIMITS`) | Migration (`20261201000000`) | Trạng thái |
| --- | --- | --- | --- | --- |
| `maxRequestsPerDayDevice` | `100` | `100` | `100` | Khớp |
| `maxRequestsPerMinuteDevice` | `5` | `5` | `5` | Khớp |
| `maxInFlightDevice` | `2` | `2` | `2` | Khớp |
| `maxRequestsPerDayGlobal` | `500` | `500` | `500` | Khớp |
| `maxOutputTokens` | `1200` | `1200` | `1200` | Khớp |
| Timeout | `40s` | `30s` (`totalTimeoutMs: 30000`) | `in_flight_timeout_seconds: 60` | Khớp & an toàn |

- **In-flight lock**: `AiScopeAndTokenGuard` và Edge Function đều giải phóng lock trong `finally`, không retry vô hạn, không phát sinh request Gemini trùng.
- **OCR invariance**: [index.ts](file:///c:/Flutter%20PJ/exampilot/supabase/functions/analyze-timetable-image/index.ts) tách nhánh `isAiAssistant` / `isAiAssistantQuota`; OCR vẫn giữ nguyên RPC `get_device_gemini_quota`, giới hạn `2/ngày`, timeout `25s`, model và payload.
- **Migration safety**: [20261201000000_relax_ai_assistant_limits.sql](file:///c:/Flutter%20PJ/exampilot/supabase/migrations/20261201000000_relax_ai_assistant_limits.sql) chỉ `INSERT ... ON CONFLICT (id) DO UPDATE` trên `public.ai_assistant_usage_config`, không reset `ai_assistant_usage_logs` hay `gemini_usage_config`.

---

## 5. Kết quả Regression Tests (sau chỉnh sửa cuối cùng)

| Lệnh kiểm tra | Kết quả |
| --- | --- |
| `dart analyze lib test` | **PASS (0 errors, 0 warnings, 6 info lints)** |
| `flutter test test/flexible_scheduling_and_ai_assistant_test.dart` | **34/34 PASS** |
| `flutter test test/phase6d_ai_timetable_test.dart test/phase7b_1_ai_exam_and_subject_import_test.dart test/phase7c_ai_study_plan_test.dart` | **52/52 PASS** |
| `flutter test test/g9_0_3_smart_timetable_ui_test.dart` | **7/7 PASS** |
| `flutter test test/g9_0_4_study_timer_integration_test.dart` (3 lần liên tiếp) | **5/5 PASS x 3** |

---

## 6. Kiểm tra Git diff & Phạm vi

- `git status -s` & `git diff --stat`: Toàn bộ thay đổi thuộc nhánh tính năng AI Assistant / Smart Timetable (`lib/`, `test/`, `docs/`, `supabase/functions/analyze-timetable-image/`, `supabase/migrations/`).
- Quét `git diff` tìm chuỗi dạng API key / JWT (`AIza...`, `sk-...`, `eyJhbGciOi...`): **0 kết quả** (không lộ secrets hay API keys).
- Không có thay đổi ngoài ý muốn đối với luồng OCR.

---

## 7. Những gì chưa thực hiện / chưa xác minh (theo ràng buộc)

1. Chưa chạy `supabase db push` cho [20261201000000_relax_ai_assistant_limits.sql](file:///c:/Flutter%20PJ/exampilot/supabase/migrations/20261201000000_relax_ai_assistant_limits.sql) lên Supabase Production (`ExampilotAI`).
2. Chưa redeploy Edge Function `analyze-timetable-image` lên Production.
3. Chưa gọi thử Gemini Production sau khi nới lỏng cấu hình (sẽ xác minh bằng E2E sau khi người dùng duyệt triển khai).
4. Chưa build APK và chưa commit/push Git.

---

**READY FOR PRODUCTION DEPLOYMENT**
