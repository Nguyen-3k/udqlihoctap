# EXAMPILOT – SMART TASK & SUBJECT MANAGEMENT + OVERDUE TASK CENTER REPORT

Ngày thực hiện: 2026-12-01  
Nhánh làm việc: `main` (`C:\Flutter PJ\exampilot`)

---

## 1. Danh sách các file đã sửa / tạo mới

### Sửa đổi
- [lib/models/task_status.dart](file:///c:/Flutter%20PJ/exampilot/lib/models/task_status.dart): Bổ sung trạng thái `TaskStatus.archivedOverdue`.
- [lib/models/study_task.dart](file:///c:/Flutter%20PJ/exampilot/lib/models/study_task.dart): Bổ sung `isArchivedOverdue`, `isActive`, `isOverdueAt`, `isOverdue12hAt`, `isOverdueOver7DaysAt`; cập nhật `isOverdue` và `isDueSoon` chỉ áp dụng cho task `isActive`.
- [lib/models/ai_assistant_models.dart](file:///c:/Flutter%20PJ/exampilot/lib/models/ai_assistant_models.dart): Bổ sung `pendingSubjectDraft` và `pendingTaskDraft` vào `AiChatMessage`.
- [lib/repositories/scheduled_session_repository.dart](file:///c:/Flutter%20PJ/exampilot/lib/repositories/scheduled_session_repository.dart): Mở getter `dbHelper` phục vụ transaction nguyên tử.
- [lib/services/smart_scheduling_engine.dart](file:///c:/Flutter%20PJ/exampilot/lib/services/smart_scheduling_engine.dart): Loại trừ task không còn hoạt động (`!task.isActive`, gồm cả `archivedOverdue`).
- [lib/services/ai/exam_pilot_ai_assistant_service.dart](file:///c:/Flutter%20PJ/exampilot/lib/services/ai/exam_pilot_ai_assistant_service.dart): Tự nhận diện/chuẩn hóa môn học (`normalizeSubjectKey`, xử lý không dấu + biến thể `i/y`), tự tạo `pendingSubjectDraft` / `pendingTaskDraft` khi thiếu, không bịa thông tin, giữ High-Utilization Scheduling.
- [lib/services/smart_timetable_save_coordinator.dart](file:///c:/Flutter%20PJ/exampilot/lib/services/smart_timetable_save_coordinator.dart): Hỗ trợ lưu nguyên tử `newSubject` + `newTask` + `scheduled_sessions` trong 1 SQLite transaction (và rollback thủ công cho Web Preview/mock), chống trùng lặp theo tên chuẩn hóa.
- [lib/widgets/ai_proposal_card.dart](file:///c:/Flutter%20PJ/exampilot/lib/widgets/ai_proposal_card.dart): Hiển thị rõ Subject và Task sắp được tạo trong proposal trước khi xác nhận.
- [lib/screens/ai_assistant_screen.dart](file:///c:/Flutter%20PJ/exampilot/lib/screens/ai_assistant_screen.dart): Truyền `pendingSubjectDraft` & `pendingTaskDraft` qua `onConfirmSmartTimetableWithDrafts`.
- [lib/screens/overview_screen.dart](file:///c:/Flutter%20PJ/exampilot/lib/screens/overview_screen.dart): Hiển thị banner nhắc nhở quá hạn 12 tiếng và lối vào `"Công việc quá hạn (N)"`; ẩn task `archivedOverdue` khỏi danh sách active.
- [lib/screens/plan_screen.dart](file:///c:/Flutter%20PJ/exampilot/lib/screens/plan_screen.dart) & [lib/screens/subject_detail_screen.dart](file:///c:/Flutter%20PJ/exampilot/lib/screens/subject_detail_screen.dart): Ẩn task `archivedOverdue` khỏi danh sách công việc đang hoạt động.
- [lib/screens/app_shell.dart](file:///c:/Flutter%20PJ/exampilot/lib/screens/app_shell.dart): Kết nối `OverdueTaskService` trong `_loadData()`, `OverdueTaskCenterScreen`, và `SaveCoordinator` với `SubjectRepository`/`TaskRepository`.
- [test/flexible_scheduling_and_ai_assistant_test.dart](file:///c:/Flutter%20PJ/exampilot/test/flexible_scheduling_and_ai_assistant_test.dart): Cập nhật Case B (`kĩ thuật lập trình`) theo hành vi tự động tạo Subject/Task draft mới.

### Tạo mới
- [lib/services/overdue_task_service.dart](file:///c:/Flutter%20PJ/exampilot/lib/services/overdue_task_service.dart): Xử lý nhắc 12 giờ (kèm cooldown 24h theo `(taskId, deadline)`), tự động archive task quá hạn > 7 ngày, khôi phục giữ lịch sử & tính `verifiedStudyMinutes`/`remainingMinutes`.
- [lib/widgets/overdue_task_center_sheet.dart](file:///c:/Flutter%20PJ/exampilot/lib/widgets/overdue_task_center_sheet.dart): Giao diện `OverdueTaskCenterScreen` ("Công việc quá hạn") với đầy đủ thông tin và 5 thao tác.
- [test/subject_task_auto_creation_and_overdue_test.dart](file:///c:/Flutter%20PJ/exampilot/test/subject_task_auto_creation_and_overdue_test.dart): Bộ test kiểm tra toàn bộ kịch bản A–J với SQLite FFI thật, `BackupService`, `SaveCoordinator`, `OverdueTaskService` và UI widget.

---

## 2. Schema, Migration & Backup/Restore

- Cột `study_tasks.status` trong SQLite hiện đang lưu kiểu `TEXT NOT NULL` (không có `CHECK` constraint), và `StudyTask.toMap()` / `fromMap()` serialize qua `status.name` (`'archivedOverdue'`).
- Do đó **không cần migration phức tạp** làm tăng version DB hay rủi ro mất dữ liệu cũ; dữ liệu cũ và backup cũ tương thích hoàn toàn.
- `BackupService` (`createBackupData`, `exportBackupJson`, `validateBackupJson`, `restoreBackup`) bảo toàn nguyên vẹn `status: archivedOverdue`, `subjectId`, `deadline` và lịch sử `StudySession` (`verifiedStudySeconds`).

---

## 3. Quy trình tạo Subject & Task tự động từ AI Assistant

1. Chuẩn hóa tên môn học bằng `normalizeSubjectKey` (không phân biệt hoa/thường, bỏ dấu tiếng Việt, đồng nhất `i`/`y` như `"kĩ"`/`"kỹ"`).
2. Nếu môn học chưa tồn tại trong `Subjects` (và chưa có draft trong `history`): tạo `Subject` draft chỉ với `id`, `name`, `description: ''` (không tự bịa giảng viên, mã môn, số tín chỉ). Nếu thiếu tên môn rõ ràng thì hỏi lại người dùng.
3. Nếu môn học chưa có task active: tạo `StudyTask` draft (tên tổng quát `"Ôn tập môn <Tên môn>"`, `estimatedMinutes`, `deadline` theo thông tin người dùng cung cấp), không tạo trùng nếu lặp yêu cầu tương tự.
4. Đưa task vào `SmartSchedulingEngine` (giữ nguyên High-Utilization Scheduling) để tạo nhiều `ScheduledStudySession`.
5. Khi người dùng bấm **Xác nhận lưu lịch**, `SmartTimetableSaveCoordinator.confirmAndSave` lưu toàn bộ `Subject` mới + `StudyTask` mới + `ScheduledStudySession`s trong **1 SQLite transaction** (hoặc rollback sạch ở Web Preview/mock), đảm bảo không bao giờ để lại `Subject` mồ côi khi có lỗi.

---

## 4. Quy tắc nhắc 12 giờ, Archive > 7 ngày & Overdue Task Center

- **Nhắc nhở 12 tiếng**: Chỉ áp dụng cho task `isActive` (`todo`/`inProgress`, không nhắc `completed` hay `archivedOverdue`) có `12 giờ <= (now - deadline.toLocal()) <= 7 ngày`. Có cơ chế cooldown 24h theo `(taskId, deadlineIso)`; khi người dùng đổi deadline, mốc nhắc được tính lại.
- **Tự động archive > 7 ngày**: Khi `now - deadline.toLocal() > 7 ngày`, `OverdueTaskService.archiveExpiredOverdueTasks` tự chuyển `status` sang `TaskStatus.archivedOverdue` mà không xóa khỏi DB.
- **Overdue Task Center (`OverdueTaskCenterScreen`)**: Mở từ thẻ `"Công việc quá hạn (N)"` trên Overview (không thêm tab Bottom Navigation). Hiển thị tên công việc, môn học, deadline ban đầu, số ngày quá hạn, `estimatedMinutes`, `verifiedMinutes`, `remainingMinutes`, trạng thái và 5 thao tác: **Khôi phục**, **Đổi hạn / Chuyển lịch**, **Học tiếp (Study Timer)**, **Hoàn thành**, **Xóa vĩnh viễn** (có dialog xác nhận). Khi khôi phục giữ nguyên `taskId`, `subjectId`, `StudySession` history và `verifiedStudySeconds`.

---

## 5. Kết quả kiểm thử

| Kiểm tra | Kết quả | Chi tiết |
| --- | --- | --- |
| `dart analyze lib test` | **PASS** | 0 errors, 0 warnings (7 `info` lints) |
| `flutter test test/subject_task_auto_creation_and_overdue_test.dart` | **PASS (6/6)** | Đạt toàn bộ kịch bản A–J và widget `OverdueTaskCenterScreen` |
| `flutter test test/flexible_scheduling_and_ai_assistant_test.dart` | **PASS (34/34)** | Bao gồm cả luồng auto-create Subject/Task cho `"kĩ thuật lập trình"` |
| `flutter test test/g9_0_2_scheduling_engine_test.dart` | **PASS (16/16)** | Bao gồm 5 test High-Utilization Scheduling |
| `flutter test test/g9_0_3_smart_timetable_ui_test.dart` | **PASS (7/7)** | Smart Timetable UI & `SaveCoordinator` |
| `flutter test test/g9_0_4_study_timer_integration_test.dart` | **PASS (5/5)** | Study Timer & ScheduledStudySession integration |

---

## 6. Vấn đề chưa xử lý / Giới hạn tuân thủ

- Không có vấn đề chặn hoặc lỗi tồn đọng trong phạm vi offline-first/local DB.
- Tuân thủ đầy đủ giới hạn: không deploy Supabase, không chạy migration Production, không gọi Gemini Production, không thay đổi secrets/quota, không build APK, không commit/push Git và không tạo branch mới.

---

**PASS**
