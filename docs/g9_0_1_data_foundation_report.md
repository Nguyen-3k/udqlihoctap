# G9.0.1 – ARCHITECTURE & DATA FOUNDATION REPORT
## Dự án ExamPilot – Smart Timetable

**Nhánh làm việc:** `main`  
**Phiên bản SQLite:** `12` → `13`  
**Trạng thái:** Hoàn thành nền tảng dữ liệu & tương thích đa nền tảng (SQLite + Web Preview + Backup/Restore)

---

## 1. Kiến trúc hiện tại đã kiểm tra

Qua đọc trực tiếp mã nguồn trước khi triển khai:

1. **`StudyTask` (`lib/models/study_task.dart`) & `study_tasks`:**
   - Đang lưu lịch đơn lẻ gắn trực tiếp trên task gồm `scheduledDate` (`scheduled_date`), `startTime` (`start_time`), `endTime` (`end_time`) (bổ sung từ Schema v11 / Phase 7A).
   - Được sử dụng bởi `TaskFormDialog`, `AiExamPlanDialog`, `PersonalCalendarService`, `ScheduleConflictService` và `ExamStudyPlanService`.
2. **`StudySession` (`lib/models/study_session.dart`) & `study_sessions`:**
   - Lưu lịch sử phiên học thực tế của Study Timer (Schema v7), có `subjectNameSnapshot`, `taskTitleSnapshot`, `verifiedStudySeconds`, `studyDate` và khóa ngoại `ON DELETE SET NULL` tới `subjects(id)` và `study_tasks(id)`.
   - Đã có sẵn trường `scheduledSessionId` (`scheduled_session_id` trong SQLite, chưa có ràng buộc khóa ngoại), được truyền qua `StudyTimerEngine.startSession(...)` và `AlarmState`.
3. **`ClassSchedule` & `ClassScheduleOccurrence` & `ClassScheduleResolver`:**
   - `class_schedules` (v8) lưu lịch học cố định hàng tuần; `class_schedule_occurrences` (v10) lưu lịch theo ngày, ghi đè, hủy buổi hoặc lịch thi (`source = 'exam'`).
   - `ClassScheduleResolver` là single source of truth cho lịch học & lịch thi.
4. **`ExamStudyPlanService` & `ScheduleConflictService`:**
   - Tính toán khung giờ trống và kiểm tra xung đột dựa trên `ClassScheduleResolver` + `StudyTask.hasScheduledTime`.
5. **`DatabaseHelper` (`lib/database/database_helper.dart`):**
   - Trước G9.0.1 đang ở `databaseVersion = 12` (bảng `app_security`).
   - `PRAGMA foreign_keys = ON` được bật trong `configureDatabase`.
   - Bảng `scheduled_sessions` và model `ScheduledStudySession` **chưa tồn tại** trong mã nguồn.
6. **Web Preview & Backup/Restore:**
   - `SessionRepository` tách biệt SQLite và Web (`WebSessionStorage` qua `localStorage` + `SessionStorageCodec`).
   - `TaskRepository` và `SubjectRepository` dùng bộ nhớ Web Preview riêng khi `useWebPreview = true` / `kIsWeb`.
   - `BackupService` xuất/nhập JSON có kiểm tra checksum Adler-32 và transaction rollback trên SQLite.

---

## 2. Thành phần có sẵn và thành phần mới

### Thành phần có sẵn được tái sử dụng / giữ nguyên
- `StudySession.scheduledSessionId` (`study_sessions.scheduled_session_id`): giữ nguyên làm liên kết mềm tới `scheduled_sessions.id`.
- `StudyTask.scheduledDate`, `startTime`, `endTime`: giữ nguyên hoàn toàn để tương thích dữ liệu cũ và các luồng Phase 7A / 7C.
- `ClassSchedule`, `ClassScheduleOccurrence`, `ClassScheduleResolver`, `ExamStudyPlanService`, `ScheduleConflictService`: không bị thay đổi.

### Thành phần mới đã tạo
- `lib/models/scheduled_study_session.dart`: Model `ScheduledStudySession`, enum `ScheduledStudySessionStatus` (`planned`, `in_progress`, `completed`, `missed`, `cancelled`) và `ScheduledStudySessionSource` (`smart_timetable`, `manual`).
- `lib/services/scheduled_session_storage_codec.dart`: Codec JSON dùng chung cho Web & Stub (`exampilot_web_scheduled_sessions_v1`).
- `lib/services/scheduled_session_storage.dart`, `scheduled_session_storage_stub.dart`, `scheduled_session_storage_web.dart`: Lớp lưu trữ bền vững trên `localStorage` (Web) và bộ nhớ giả lập (non-Web test).
- `lib/repositories/scheduled_session_repository.dart`: Repository CRUD, batch insert (cho bước xác nhận đề xuất sau này), truy vấn theo ngày / khoảng ngày / `taskId` / `subjectId` / `status`.
- `test/g9_0_1_data_foundation_test.dart`: Bộ kiểm thử chuyên biệt cho G9.0.1.

### Giải thích điều chỉnh trường & kiểu dữ liệu
- **Không lưu cột `estimated_minutes` trùng lặp trong `scheduled_sessions`:** Vì buổi học dự kiến nằm trong một ngày (`scheduled_date`) với `start_time` và `end_time` (`HH:mm`), thời lượng được tính an toàn qua getter `durationMinutes` (và alias `estimatedMinutes => durationMinutes`). Điều này tránh lệch dữ liệu giữa khung giờ và thời lượng.
- **Trạng thái suy diễn `missed`:** Cột `status` vẫn hỗ trợ giá trị `'missed'` trong DB, đồng thời model cung cấp `isMissedAt(DateTime nowLocal)` và `effectiveStatusAt(DateTime nowLocal)` để suy diễn an toàn khi một buổi `planned` đã qua `end_time` mà không cần chạy tác vụ ngầm ghi đè CSDL.
- **`task_id` cho phép `NULL`:** Cho phép tạo buổi học thủ công ở mức môn học (không gắn task cụ thể), tương đồng với `StudySession.taskId`.
- **`is_locked` lưu `INTEGER` (`0`/`1`):** Chuẩn hóa theo quy ước SQLite của ExamPilot (`reminder_enabled`, `is_active`...).

---

## 3. Sơ đồ quan hệ dữ liệu

```text
+------------------+          +------------------------+
|     subjects     |          |      study_tasks       |
|  id (PK)         |<----+    |  id (PK)               |
+------------------+     |    |  subject_id            |
        ^                |    |  scheduled_date (cũ)   |
        | ON DELETE      |    |  start_time (cũ)       |
        | CASCADE        |    |  end_time (cũ)         |
        |                |    +------------------------+
        |                |                ^
        |                |                | ON DELETE CASCADE (nullable)
+-----------------------------------------+------------+
|                 scheduled_sessions (v13)             |
|  id (PK)                                             |
|  task_id (FK -> study_tasks.id, nullable)            |
|  subject_id (FK -> subjects.id, NOT NULL)            |
|  scheduled_date, start_time, end_time                |
|  status, source, is_locked, created_at, updated_at   |
+------------------------------------------------------+
        ^
        | soft reference (scheduled_session_id, không CASCADE)
+------------------------------------------------------+
|                 study_sessions (v7)                  |
|  id (PK), subject_id (ON DELETE SET NULL),           |
|  task_id (ON DELETE SET NULL), scheduled_session_id, |
|  subject_name_snapshot, task_title_snapshot,         |
|  verified_study_seconds, study_date, status          |
+------------------------------------------------------+
```

- **Khi xóa `StudyTask` hoặc `Subject`:**
  - SQLite (`PRAGMA foreign_keys = ON`): Tự động xóa các bản ghi `scheduled_sessions` phụ thuộc (`ON DELETE CASCADE`).
  - Web Preview: `TaskRepository.deleteTask` và `SubjectRepository.deleteSubject` gọi `WebScheduledSessionStorage.deleteByTaskId` / `deleteBySubjectId` để đảm bảo hành vi đồng nhất 100% với SQLite.
  - **Lịch sử `StudySession`:** Tuyệt đối không bị mất vì `study_sessions` không có `ON DELETE CASCADE` từ `scheduled_sessions`, `study_tasks` hay `subjects` (và giữ snapshot tên môn/tên bài).

---

## 4. Migration và khả năng tương thích

- **Nâng cấp SQLite `12 → 13`:**
  - `_onCreate` tạo bảng `scheduled_sessions` cùng 4 index (`idx_sched_sessions_date`, `idx_sched_sessions_task_id`, `idx_sched_sessions_subject_id`, `idx_sched_sessions_status`).
  - `_onUpgrade` kiểm tra `if (oldVersion < 13)` và gọi `createScheduledSessionsTable(db)` một cách idempotent (`CREATE TABLE IF NOT EXISTS`).
  - `resetSelectedData` kiểm tra sự tồn tại của `scheduled_sessions` trước khi xóa theo `resetTasks` / `resetSubjects`, đồng thời không xóa `scheduled_sessions` khi chỉ chọn `resetSessions` (xóa lịch sử timer).
- **Tương thích dữ liệu cũ (`StudyTask.scheduledDate`, `startTime`, `endTime`):**
  - Không tự động di chuyển hay xóa lịch cũ trên `study_tasks` trong quá trình migration.
  - Phân tách nguồn sự thật rõ ràng: lịch đơn lẻ cũ nằm trên `study_tasks`; các buổi học phân bổ theo phiên (Smart Timetable / nhiều buổi cho 1 task) nằm trong `scheduled_sessions`.
- **Tương thích Backup/Restore:**
  - `BackupService.createBackupData()` xuất thêm `scheduledSessions` và `metadata.totalScheduledSessions` khi truyền `scheduledSessionRepository`.
  - `validateBackupJson` và `restoreBackup` chấp nhận cả file backup cũ (không có khóa `scheduledSessions`) lẫn file backup mới, đồng thời đảm bảo toàn vẹn khóa ngoại khi khôi phục.

---

## 5. Các file đã sửa / tạo

### Tạo mới
- `lib/models/scheduled_study_session.dart`
- `lib/services/scheduled_session_storage_codec.dart`
- `lib/services/scheduled_session_storage.dart`
- `lib/services/scheduled_session_storage_stub.dart`
- `lib/services/scheduled_session_storage_web.dart`
- `lib/repositories/scheduled_session_repository.dart`
- `test/g9_0_1_data_foundation_test.dart`
- `docs/g9_0_1_data_foundation_report.md`

### Chỉnh sửa
- `lib/database/database_helper.dart` (nâng lên v13, thêm `scheduled_sessions`, cập nhật `resetSelectedData`)
- `lib/repositories/task_repository.dart` (đồng bộ cascade xóa `WebScheduledSessionStorage` khi xóa task trên Web Preview)
- `lib/repositories/subject_repository.dart` (đồng bộ cascade xóa `WebScheduledSessionStorage` khi xóa subject trên Web Preview)
- `lib/services/backup_service.dart` (hỗ trợ backup/restore `scheduledSessions` tương thích ngược)

---

## 6. Test đã chạy và kết quả thực tế

1. **`dart analyze lib test`**
   - Kết quả: `No issues found!` (Exit code `0`).
2. **`flutter test test/g9_0_1_data_foundation_test.dart test/backup_restore_test.dart`**
   - Kết quả: **29/29 tests passed** (`All tests passed!`, Exit code `0`), gồm:
     - 7 test mới trong `g9_0_1_data_foundation_test.dart` (model serialization, validation, derived `missed`, migration v12→v13 bảo toàn lịch cũ, SQLite CRUD + FK cascade + giữ nguyên `StudySession`, Web persistence + corrupt JSON + cascade, Backup/Restore).
     - 22 test trong `backup_restore_test.dart`.
3. **`flutter test test/phase7a_2_ui_ux_polish_test.dart --name "resetSelectedData"`**
   - Kết quả: **2/2 tests passed** (`All tests passed!`, Exit code `0`) sau khi bổ sung kiểm tra bảng tồn tại trong `resetSelectedData`.
4. **Lần chạy toàn bộ `flutter test` trước đó (trước khi sửa `resetSelectedData`):**
   - `498` test pass, `5` test fail:
     - `1` test fail do `resetSelectedData` (đã sửa và xác nhận pass ở mục 3).
     - `4` test UI `PlanScreen` có sẵn phụ thuộc ngày Chủ nhật (`2026-11-29`) / overflow 29px ở màn hình hẹp `320dp` trong `phase7a_2_ui_ux_polish_test.dart`, `phase7a_personal_calendar_test.dart` và `regression_g8_6_test.dart` (không thuộc phạm vi chỉnh sửa UI của G9.0.1).

---

## 7. Các rủi ro còn tồn tại

1. **Chưa tích hợp `ScheduledSessionRepository` vào tầng UI / State / `StudyTimerEngine`:** G9.0.1 chỉ xây dựng nền tảng dữ liệu; việc đọc `scheduled_sessions` vào `PersonalCalendarService`, `ScheduleConflictService`, và cập nhật trạng thái `in_progress`/`completed` tự động từ `StudyTimerEngine` sẽ cần được nối ở các giai đoạn tiếp theo (G9.0.2+).
2. **Hai mô hình lịch cho công việc (`StudyTask.scheduledDate` cũ và `scheduled_sessions` mới):** Tầng UI/Service ở G9.0.2+ cần quy ước rõ thứ tự ưu tiên hoặc tránh người dùng tạo trùng khung giờ cho cùng một task ở cả hai nơi.
3. **Backup từ UI (`ProfileScreen`):** Khi tích hợp `ScheduledSessionRepository` vào `ProfileScreen` ở giai đoạn sau, cần truyền `scheduledSessionRepository` vào `BackupService` để bản sao lưu người dùng bấm từ UI bao gồm luôn `scheduled_sessions`.
4. **Hồi quy UI `PlanScreen` có sẵn trên màn hình `320dp` / ngày Chủ nhật:** 4 test UI cũ đang fail như ghi nhận ở mục 6 cần được xử lý riêng nếu chạm tới `PlanScreen`.
