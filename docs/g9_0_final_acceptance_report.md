# G9.0 – FINAL ACCEPTANCE REPORT
## ExamPilot – Smart Timetable & Study Timer Integration (G9.0.1 – G9.0.4)

**Nhánh làm việc:** `main`  
**Phiên bản SQLite:** `13` (`scheduled_sessions`)  
**Trạng thái:** Hoàn thành toàn bộ giai đoạn G9.0.1 → G9.0.4, vượt qua toàn bộ bộ test mục tiêu và phân tích tĩnh.

---

## 1. Tổng quan kiến trúc G9.0

Smart Timetable được xây dựng theo kiến trúc **Local-First, Đề xuất rồi chờ xác nhận (Phương án A)** trên 4 lớp tách biệt rõ ràng:
1. **Tầng dữ liệu (G9.0.1):**
   - Bảng SQLite `scheduled_sessions` (v13, khóa ngoại `ON DELETE CASCADE` tới `study_tasks(id)` và `subjects(id)`) và lớp lưu trữ Web `WebScheduledSessionStorage` (`localStorage` key `exampilot_web_scheduled_sessions_v1`).
   - `ScheduledSessionRepository` thống nhất CRUD & batch transaction trên cả Android và Web.
   - Tương thích ngược hoàn toàn với `StudyTask.scheduledDate`/`startTime`/`endTime` và `BackupService`.
2. **Engine lập lịch ngoại tuyến (G9.0.2):**
   - `SmartSchedulingEngine` chạy 100% offline, xác định (deterministic, không random, không gọi Gemini), tái sử dụng `ClassScheduleResolver` và `ScheduleConflictService`.
3. **Giao diện & Xác nhận lưu nguyên tử (G9.0.3):**
   - `SmartTimetableSection` nhúng trực tiếp vào tab Lịch cá nhân (`PlanTab.calendar`, không thêm tab thứ 6).
   - `SmartTimetableSetupDialog` → `SmartTimetablePreviewDialog` → `SmartTimetableSaveCoordinator` (tải lại lịch nền, kiểm tra xung đột/task/deadline, chống double-click, lưu transaction).
4. **Kết nối Study Timer & Học bù (G9.0.4):**
   - `ScheduledSessionProgressService` liên kết mềm `StudySession.scheduledSessionId` ↔ `ScheduledStudySession.id`, tính tiến độ chỉ từ `verifiedStudySeconds` và tạo đề xuất học bù không tự động lưu.

---

## 2. Các tính năng đã hoàn thành

- **Quản lý buổi học dự kiến:** Lưu trữ bền vững trên SQLite (Android) và `localStorage` (Web Preview), hỗ trợ sao lưu & khôi phục.
- **Tạo đề xuất thông minh:** Tính thời lượng còn lại, chấm điểm đa tiêu chí, chia nhỏ buổi hợp lý với khoảng nghỉ `breakGapMinutes`, tôn trọng giới hạn ngày `maxDailyStudyMinutes`, không xếp qua `23:59`, không xếp trong quá khứ và không vượt deadline / giờ thi.
- **Xem trước & Chỉnh sửa trước khi lưu:** Cho phép đổi ngày, giờ, thời lượng, xóa buổi, tạo lại đề xuất, xác nhận thay thế lịch cũ (tùy chọn riêng) và kiểm tra xung đột tức thì.
- **Kết nối Study Timer thực tế:** Bấm **"Bắt đầu học"** từ một buổi `ScheduledStudySession` sẽ mở `StudyTimerScreen` gắn sẵn `scheduledSessionId`, môn học, công việc và thời lượng dự kiến.
- **Học bù khi bỏ lỡ / học dở:** Nút **"Đề xuất học bù"** tính chính xác `missingMinutes` và mở màn hình xem trước để người dùng xác nhận lưu.

---

## 3. Cách liên kết lịch dự kiến và Study Timer

- **Bắt đầu học từ buổi dự kiến:**
  - `AppShell._handleStartStudyFromScheduled` mở `StudyTimerScreen(initialScheduledSession: session, ...)`.
  - `StudyTimerScreen._handleStartSession` truyền `scheduledSessionId: widget.initialScheduledSession?.id` vào `StudyTimerEngine.startSession(...)`.
  - Không tạo `StudyTask` mới, không tạo `ScheduledStudySession` mới, không sửa khung giờ dự kiến.
- **Học tự do:** Khi mở Timer không qua `ScheduledStudySession`, `scheduledSessionId` là `null`, giữ nguyên 100% hành vi hiện có.
- **Đồng bộ trạng thái tự động (`AppShell._syncSessionsFromRepository`):**
  - Mỗi khi `StudyTimerEngine` chuyển trạng thái (start, pause, resume, complete, cancel, recovery), `ScheduledSessionProgressService.syncWithStudySessions(...)` cập nhật trạng thái lưu trữ:
    - `in_progress`: khi có ít nhất 1 `StudySession` liên kết đang ở trạng thái `isActiveOrPending`.
    - `completed`: khi tổng `verifiedMinutes >= scheduledSession.durationMinutes`.
    - `planned`: khi chưa bắt đầu hoặc phiên đã dừng/hủy mà chưa đạt đủ thời lượng dự kiến.
    - `missed`: **chỉ suy diễn an toàn trên UI** (`evaluateProgress` / `effectiveStatusAt`) khi quá giờ kết thúc mà chưa đủ tiến độ; **không tự động ghi `missed` vào DB** khi người dùng mở app muộn hoặc tắt thiết bị.

---

## 4. Cách tính thời gian học thực tế & Thống kê

- **Nguồn chân lý duy nhất cho thời gian thực tế:** `StudySession.verifiedStudySeconds`.
  - Công thức: `verifiedMinutes = sum(session.verifiedStudySeconds) ~/ 60` (hỗ trợ cộng dồn nhiều `StudySession` liên kết với cùng một `ScheduledStudySession`).
  - **Không** tính thời gian nghỉ (`accumulatedBreakSeconds`), **không** tính thời gian chưa chốt sổ, **không** dùng `StudyTask.actualMinutes` thay thế.
- **Xử lý các tình huống thực tế:**
  - *Học sớm / học muộn:* vẫn cộng dồn bình thường qua `scheduledSessionId`.
  - *Học lâu hơn dự kiến:* `verifiedMinutes >= durationMinutes` → `completed`, `missingMinutes = 0`.
  - *Tạm dừng / Bỏ dở / Hoàn thành một phần:* chỉ phần `verifiedStudySeconds` đã chốt được cộng; phần còn thiếu hiển thị qua `missingMinutes` và mở khóa nút **Đề xuất học bù**.
- **Bảo toàn Study Streak & Weekly Goal:** `StudyStreak.fromSessions(_sessions)` và thống kê chỉ đọc từ `study_sessions` / `study_activities`, tuyệt đối không cộng trùng từ `scheduled_sessions`.

---

## 5. Các tình huống đã kiểm thử (G9.0.4)

- Bắt đầu Timer từ `ScheduledStudySession` → chuyển `in_progress` → hoàn thành đủ giờ → `completed`.
- Pause / Resume và Interrupted Recovery (không cộng trùng thời gian nghỉ/pause).
- Học không đủ thời lượng → không bị đánh dấu `completed` sai, hiển thị chính xác `missingMinutes`.
- Nhiều phiên học (`StudySession`) cộng dồn cho cùng một `ScheduledStudySession`.
- Học vượt thời lượng dự kiến (`verifiedMinutes > durationMinutes`).
- Buổi bị bỏ lỡ (`missed`) suy diễn hiển thị mà không tự ghi đè DB; đề xuất học bù không tự lưu nếu chưa xác nhận.
- Học tự do (`scheduledSessionId == null`), bảo toàn Study Streak, Weekly Goal và xóa task vẫn giữ nguyên lịch sử `StudySession`.

---

## 6. Danh sách Test Pass / Fail & Phân tích tĩnh

1. **`dart analyze lib test`**
   - Kết quả: **`No issues found!`** (Exit code `0`).
2. **`flutter test`** trên 11 bộ kiểm thử trọng tâm (chạy sau lần chỉnh sửa cuối cùng):
   - `test/g9_0_1_data_foundation_test.dart` — **PASS**
   - `test/g9_0_2_scheduling_engine_test.dart` — **PASS**
   - `test/g9_0_3_smart_timetable_ui_test.dart` — **PASS**
   - `test/g9_0_4_study_timer_integration_test.dart` — **PASS** (5/5)
   - `test/phase1_study_session_foundation_test.dart` — **PASS**
   - `test/phase2_study_timer_engine_test.dart` — **PASS**
   - `test/phase3_study_timer_ui_test.dart` — **PASS**
   - `test/overview_and_streak_test.dart` — **PASS**
   - `test/statistics_test.dart` — **PASS**
   - `test/backup_restore_test.dart` — **PASS**
   - `test/widget_test.dart` — **PASS**
   - **Tổng cộng:** **179 / 179 tests passed** (`All tests passed!`, Exit code `0`).
3. **Ghi nhận ngoài phạm vi G9.0 (từ lần chạy toàn repo ở G9.0.1):**
   - Có 4 test UI cũ của `PlanScreen` (`phase7a_2_ui_ux_polish_test.dart`, `phase7a_personal_calendar_test.dart`, `regression_g8_6_test.dart`) liên quan tới bố cục màn hình siêu hẹp `320dp` (overflow 29px ở hàng header tuần) và phụ thuộc ngày Chủ nhật, không phát sinh từ G9.0.

---

## 7. Lỗi còn tồn tại / Hạn chế

- Không còn lỗi chức năng hay cảnh báo phân tích tĩnh nào trong phạm vi G9.0.1 – G9.0.4.
- Nhắc nhở/báo thức OS (`NotificationScheduler`) hiện vẫn dựa trên lịch học cố định (`ClassScheduleResolver`) và hạn chót `StudyTask`; việc gắn báo thức riêng cho từng `ScheduledStudySession` có thể mở rộng ở phase sau nếu cần.

---

## 8. Khả năng tương thích Android / Web

- **Android (SQLite v13):** Migration idempotent `12 → 13`, khóa ngoại `ON DELETE CASCADE` giữ sạch `scheduled_sessions` khi xóa task/môn học mà bảo toàn `study_sessions`.
- **Web Preview (`localStorage`):** `WebScheduledSessionStorage` lưu độc lập dưới khóa `exampilot_web_scheduled_sessions_v1`, có cơ chế dọn cascade tương đương khi xóa task/môn học.

---

## 9. Các bước nghiệm thu thủ công cần thiết

1. Mở ứng dụng → vào tab **Lịch** → kiểm tra khối **Lịch thông minh** hiển thị đúng số buổi, tổng phút, công việc chưa xếp.
2. Nhấn **Tạo kế hoạch thông minh** → chọn khoảng ngày và công việc → nhấn **Tạo đề xuất** → kiểm tra các buổi đề xuất không trùng lịch học cố định / lịch thi.
3. Thử sửa giờ/thời lượng một buổi, xóa một buổi, bấm **Hủy** và xác nhận dữ liệu chưa lưu.
4. Tạo lại đề xuất → bấm **Xác nhận lưu** → mở rộng khối **Lịch thông minh** để thấy danh sách buổi học đã lưu.
5. Bấm **Bắt đầu học** trên một buổi vừa lưu → hoàn thành hoặc dừng sớm trên Study Timer → quay lại tab **Lịch** kiểm tra tiến độ (`Đã học X/Yp`) và thử nút **Đề xuất học bù** nếu còn thiếu giờ.
6. Kiểm tra tab **Tổng quan** và **Thống kê** để xác nhận thời gian học thực tế, Study Streak và Weekly Goal chỉ tính từ `StudySession` thực tế, không bị cộng trùng.
