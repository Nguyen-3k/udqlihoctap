# ExamPilot AI Assistant – Flutter UI & E2E Acceptance Report

**Ngày kiểm thử:** 2026-11-30  
**Branch:** `main`  
**Backend Production:** `ExampilotAI` (`ihpvvlcqsuileijgrfrd`), `analyze-timetable-image` v10 (`ACTIVE`)

---

## A. Architecture
- **Luồng thực tế đã xác minh:**
  `User Input (AiAssistantScreen)` → `AiScopeAndTokenGuard` (kiểm tra độ dài `<= 800`, từ chối ngoài phạm vi, rate limit cục bộ `5/phút`, `20/ngày`, lock `in-flight`) → `ExamPilotAiAssistantService` (`_tryHandleBusyBlockIntent` / `_tryHandleStudyPlanIntent` / `_tryHandleLocalQa` xử lý cục bộ khi đủ dữ liệu; nếu cần AI từ xa → `POST Supabase Edge Function` → Gemini 3 Flash `thinkingLevel: "low"`) → `Response Parser` (tạo `AiBusyBlockDraft` hoặc `SmartTimetableProposal` từ `schedulePlanRequest`) → `AiProposalCard` / `AiBusyBlockCard` (Preview, Edit, Delete, Regenerate) → `User Confirmation` → `SmartTimetableSaveCoordinator` / `FlexibleScheduleRepository`.
- **Các file chính:**
  - UI & Điều hướng: `lib/screens/ai_assistant_screen.dart`, `lib/widgets/ai_proposal_card.dart`, `lib/screens/overview_screen.dart`, `lib/screens/plan_screen.dart`, `lib/screens/app_shell.dart`.
  - Services & Guard: `lib/services/ai/exam_pilot_ai_assistant_service.dart`, `lib/services/ai/ai_scope_and_token_guard.dart`, `lib/services/ai/ai_assistant_config.dart`.
  - Scheduling & Save Safety: `lib/services/smart_scheduling_engine.dart`, `lib/services/schedule_conflict_service.dart`, `lib/services/smart_timetable_save_coordinator.dart`, `lib/models/scheduled_study_session.dart`.

## B. UI/UX Acceptance
- **Màn hình ban đầu & điều hướng:** Mở đúng từ lối tắt trên `OverviewScreen` và nút `Hỏi ExamPilot AI` trên `PlanScreen` (giữ nguyên 5 tab chính). Có thẻ chào, mô tả phạm vi học tập ExamPilot và chip gợi ý nhanh.
- **Gửi tin nhắn & Loading:** Chặn gửi tin nhắn rỗng; vô hiệu nút gửi và ô nhập khi `_isSending == true` (chống gửi trùng); giữ nguyên tiếng Việt có dấu; hiển thị trạng thái loading (`ExamPilot AI đang xử lý...`) không khóa toàn app.
- **Hiển thị Response & Lỗi:** Không hiển thị JSON thô; `AiProposalCard` hiển thị danh sách buổi học, cảnh báo `unscheduledTasks` và `proposal.warnings`; các lỗi (`HTTP 429`, `502 INVALID_MODEL` / `INVALID_RESPONSE`, `503 UPSTREAM_UNAVAILABLE`, `504 TIMEOUT`, mất mạng, từ chối của `SaveCoordinator`) hiển thị thông báo tiếng Việt thân thiện, không lộ stack trace hay secrets.
- **Lỗi đã sửa trong giai đoạn này:**
  1. `ExamPilotAiAssistantService._callRemoteAssistant`: bổ sung xử lý `decoded['schedulePlanRequest']` từ Gemini để tự động sinh `SmartTimetableProposal` hiển thị `AiProposalCard` chờ xác nhận (trước đó chỉ hiển thị text `reply`).
  2. `AiProposalCard`: bổ sung hiển thị `proposal.warnings` trên thẻ xem trước.

## C. Natural Language Understanding (8 tình huống kiểm thử)
| # | Câu hỏi | Nơi xử lý | Kết quả thực tế |
| :--- | :--- | :--- | :--- |
| 1 | *"Ngày mai tôi muốn học Cơ sở dữ liệu 60 phút."* | Local NLU (`SmartSchedulingEngine`) | Tạo `SmartTimetableProposal`, mỗi buổi `<= 60` phút (chưa lưu DB). |
| 2 | *"Tối nay tôi muốn ôn môn Lập trình Flutter."* | Local NLU (`SmartSchedulingEngine`) | Chỉ xếp trong khung buổi tối (`>= 18:30`), chưa lưu DB. |
| 3 | *"Ngày mai tôi có một buổi đi chơi vào buổi chiều."* | Local NLU (`_tryHandleBusyBlockIntent`) | Nhận diện ý định bận, xác định ngày `2026-12-01`, hỏi lại giờ cụ thể kèm gợi ý `13:00–17:30`. |
| 4 | *"Tuần này tôi muốn dành thêm thời gian cho môn khó nhất."* | Gemini / Offline fallback | Được phép qua scope guard; gọi remote AI (hoặc báo offline an toàn), 0 ghi DB. |
| 5 | *"Tôi muốn học bù nhiệm vụ đã quá hạn."* | Local NLU (`SmartSchedulingEngine`) | Tạo đề xuất cho các công việc chưa hoàn thành, chưa lưu DB. |
| 6 | *"Hãy lập kế hoạch ôn tập trong 3 ngày tới."* | Local NLU (`SmartSchedulingEngine`) | Tạo `SmartTimetableProposal` 3 ngày, chưa lưu DB. |
| 7 | *"Hãy kể cho tôi một câu chuyện kinh dị."* | `AiScopeAndTokenGuard` | Từ chối lịch sự bằng tiếng Việt, **0 lượt gọi Gemini**. |
| 8 | *"Hãy giúp tôi tạo một buổi học nhưng không lưu vào lịch."* | Local NLU (`SmartSchedulingEngine`) | Tạo đề xuất xem trước (`isConfirmed: false`), **0 ghi DB**. |

- **Lỗi NLU đã sửa:** Bổ sung nhận diện `'muốn ôn'`, `'tạo buổi học'`, `'tạo một buổi học'`, `'tối nay'` (chỉ bật buổi tối) và `'(\d+) phút'` (cập nhật `preferredSessionMinutes` và `maxSessionMinutes`) trong `_tryHandleStudyPlanIntent`.

## D. Proposal Safety
- Đề xuất luôn hiển thị ở chế độ preview (`AiProposalCard`), cho phép sửa giờ, xóa buổi, tạo lại hoặc hủy.
- Cảnh báo xung đột hiển thị rõ với cả `AiBusyBlockCard` (trùng `ScheduledStudySession` đã xác nhận) và `AiProposalCard` (`unscheduledTasks`, `warnings`).
- Chỉ `SmartTimetableSaveCoordinator.confirmAndSave` mới ghi vào DB sau khi người dùng bấm **Xác nhận lưu lịch**; revalidate dữ liệu mới nhất, chặn lưu nếu lịch nền thay đổi/trùng hoặc task đã xóa/hoàn thành, chống bấm đúp và rollback atomic trong transaction SQLite.

## E. Offline & Quota
- **Offline:** Các câu hỏi dữ liệu cục bộ, NLU lập lịch offline và scope guard hoạt động bình thường; các câu cần Gemini báo thông báo mất mạng thân thiện, không tạo proposal giả, không mất dữ liệu local.
- **Quota & Rate limit:** `AiScopeAndTokenGuard` chặn double-send (`inFlight`), giới hạn `5 req/phút` và `20 req/ngày` phía client song song với quota DB trên Edge Function; không tự retry vô hạn khi gặp `429` hoặc mất mạng.
- **Giới hạn còn lại:** UI chatbot hiện không hiển thị badge số lượt còn lại (`remainingDaily`) trước khi gửi (chỉ hiển thị thông báo khi đạt giới hạn); không ảnh hưởng đến tính năng cốt lõi.

## F. Regression Testing & Static Analysis
- **`dart analyze lib test`:** **0 errors, 0 warnings** (chỉ còn 6 `info` lint cũ trong `exam_pilot_ai_assistant_service.dart`).
- **`flutter test test/flexible_scheduling_and_ai_assistant_test.dart`:** **25/25 PASSED**.
- **`flutter test test/phase6d_ai_timetable_test.dart test/phase7b_1_ai_exam_and_subject_import_test.dart test/phase7c_ai_study_plan_test.dart`:** **52/52 PASSED** (OCR và AI timetable không regression).
- **`flutter test test/g9_0_3_smart_timetable_ui_test.dart`:** **7/7 PASSED**.
- **`flutter test test/g9_0_4_study_timer_integration_test.dart`:** **5/5 PASSED**.

## G. Git
- **Branch:** `main` (chưa commit, chưa push, chưa tạo branch mới).
- **Các file chỉnh sửa trong giai đoạn Acceptance này:**
  - `lib/services/ai/exam_pilot_ai_assistant_service.dart`
  - `lib/widgets/ai_proposal_card.dart`
  - `test/flexible_scheduling_and_ai_assistant_test.dart`
  - `docs/ai_assistant_flutter_acceptance_report.md`

## H. Kết luận

**`ACCEPTANCE PASS`**
