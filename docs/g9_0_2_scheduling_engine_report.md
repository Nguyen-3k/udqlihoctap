# G9.0.2 – SMART SCHEDULING ENGINE REPORT
## ExamPilot – Thuật toán lập lịch thông minh

**Nhánh làm việc:** `main`  
**Trạng thái:** Hoàn thành engine đề xuất lịch học ngoại tuyến, không tự động ghi CSDL, không sửa UI.

---

## 1. Kiến trúc & Thuật toán tổng quan

`SmartSchedulingEngine` (`lib/services/smart_scheduling_engine.dart`) là dịch vụ thuần túy, chạy **100% offline**, **xác định (deterministic, không dùng random)** và **không gọi Gemini**.

Quy trình tạo đề xuất (`generateProposal(...)`):
1. **Kiểm tra cấu hình (`SmartSchedulingConfig.validate()`):** Xác thực `horizonDays`, `minSessionMinutes`, `preferredSessionMinutes`, `maxSessionMinutes`, `breakGapMinutes`, `maxDailyStudyMinutes` và `studyWindows`.
2. **Xác định ranh giới thi theo môn:** Quét `ClassScheduleOccurrence` (`source == 'exam'`, `!isCancelled`) để lấy thời điểm bắt đầu thi sớm nhất của từng `subjectId`.
3. **Tính thời lượng còn lại & lọc task hợp lệ:**
   - Công thức: `remainingMinutes = max(0, task.estimatedMinutes - verifiedStudyMinutes)`.
   - `verifiedStudyMinutes = sum(session.verifiedStudySeconds) ~/ 60` với các `StudySession` có `taskId == task.id`.
   - Tuyệt đối không dùng `accumulatedBreakSeconds`, thời gian Timer chưa xác minh, hay `StudyTask.actualMinutes`.
   - Trừ tiếp `alreadyScheduledMinutes` từ các `ScheduledStudySession` đã xác nhận (`planned` / `in_progress`).
4. **Chấm điểm và sắp xếp ưu tiên task:** Sắp xếp giảm dần theo `priorityScore` và tie-breaker xác định.
5. **Tìm khung giờ trống & phân bổ từng buổi:** Chia nhỏ công việc thành các buổi hợp lý (`minSessionMinutes`..`maxSessionMinutes`), chừa `breakGapMinutes` giữa 2 buổi liên tiếp, không vượt `maxDailyStudyMinutes`, không vượt `deadline` hoặc giờ thi, không qua ranh giới `23:59` và không tạo buổi trong quá khứ.
6. **Kiểm tra xung đột lần cuối:** Gọi `ScheduleConflictService.validateProposalConflicts(...)` trước khi trả về `SmartTimetableProposal`.

---

## 2. Công thức Scoring

Mỗi công việc đủ điều kiện lập lịch được tính tổng điểm ưu tiên xác định:

$$\text{Score} = \text{Urgency} + \text{Priority} + \text{Understanding} + \text{ProgressLag} + \text{Remaining}$$

Trong đó:
1. **Deadline gần (`Urgency`):**
   - Có `deadline`: `500.0 / (max(0.1, daysUntilDeadline) + 1.0)`.
   - Không có `deadline` nhưng môn có lịch thi: `300.0 / (max(0.1, daysUntilExam) + 1.0)`.
   - Không có cả hai: `20.0`.
2. **Mức độ ưu tiên (`TaskPriority`):**
   - `high`: `+120.0`, `medium`: `+60.0`, `low`: `+20.0`.
3. **Mức độ hiểu bài (`UnderstandingLevel`):**
   - `notUnderstood`: `+80.0`, `partiallyUnderstood`: `+45.0`, `null` (chưa đánh giá): `+30.0`, `mastered`: `+10.0`.
4. **Mức độ trễ tiến độ (`ProgressLag`):**
   - `(1.0 - verifiedMinutes / estimatedMinutes) * 30.0`, cộng thêm `min(100.0, (remainingMinutes / max(0.5, daysLeft)) * 0.5)` nếu có `deadline`.
5. **Thời gian còn lại (`Remaining`):**
   - `min(50.0, remainingMinutes / 10.0)`.
6. **Tie-breaker khi bằng điểm:** `deadline` sớm hơn → `priority` cao hơn → `remainingMinutes` lớn hơn → `task.id` tăng dần.

---

## 3. Quy tắc tìm giờ trống

Trên từng ngày `d` từ `today` đến `today + horizonDays - 1`:
- **Khung giờ nền (`studyWindows`):** Có thể chỉnh sửa qua `SmartSchedulingConfig.studyWindows` (mặc định có thể chỉnh sửa: `07:00–11:30`, `13:30–17:30`, `19:00–22:00`), luôn cắt trong `[0, 1440]` (không vượt `23:59`).
- **Chống xếp trong quá khứ:** Với ngày hôm nay (`offset == 0`), mọi khung giờ được cắt từ `nowLocal + leadTimeMinutes` (làm tròn lên bội 5 phút).
- **Trừ toàn bộ khoảng bận:**
  1. `ClassScheduleResolver.resolveForDate(...)` (lịch cố định, lịch riêng theo ngày, lịch điều chỉnh ghi đè, tự động bỏ qua buổi `cancelled`, và lịch thi).
  2. `ScheduledStudySession` đã xác nhận (`planned` / `in_progress`).
  3. `StudyTask` cũ chưa hoàn thành có `hasScheduledTime`.
  4. `StudySession` đang diễn ra (`isActiveOrPending`) nếu có khung giờ trong ngày.
- **Chống ép học liên tục & quá tải ngày:** Sau mỗi buổi mới được đặt `[sStart, sEnd]`, con trỏ trống tịnh tiến thêm `breakGapMinutes` (`15` phút mặc định) và trừ vào ngân sách `maxDailyStudyMinutes` (`240` phút mặc định).

---

## 4. Các trường hợp chưa phân bổ (`UnscheduledTaskItem` & `warnings`)

Engine **không âm thầm bỏ qua** các task gặp vấn đề; mọi trường hợp không xếp đủ đều được đưa vào `unscheduledTasks` kèm `unallocatedMinutes` và `warnings`:
- `estimatedMinutes <= 0`: đưa vào `unscheduledTasks` (`unallocatedMinutes = 0`) kèm lý do thiếu thời lượng ước tính.
- **Task quá hạn (`deadline <= nowLocal`):** không xếp sau deadline, đưa vào `unscheduledTasks` với toàn bộ `remainingToPlan`.
- **Môn học đã tới/qua giờ thi (`examCutoff <= nowLocal`):** không xếp sau giờ thi, đưa vào `unscheduledTasks`.
- **Không đủ giờ trống trước deadline/giờ thi hoặc hết `horizonDays`:** giữ các buổi đã xếp được và đưa phần phút còn thiếu vào `unscheduledTasks`.
- *(Các task đã hoàn thành, đã học đủ `verifiedStudyMinutes >= estimatedMinutes`, đã có `hasScheduledTime` hoặc đã được phủ kín bởi `confirmedScheduledSessions` không cần xếp thêm.)*

---

## 5. Kiểm tra xung đột 2 lớp (`ScheduleConflictService`)

`ScheduleConflictService` (`lib/services/schedule_conflict_service.dart`) được mở rộng thêm:
- `checkScheduledSessionConflict(...)`: kiểm tra xung đột với `ClassScheduleResolver`, `StudyTask` có lịch cũ, `ScheduledStudySession` đã xác nhận và `StudySession` đang chạy.
- `validateProposalConflicts(...)`:
  1. **Lần 1 (Khi tạo đề xuất):** chạy tự động ở cuối `SmartSchedulingEngine.generateProposal(...)` để bảo đảm 100% các buổi đề xuất không chồng lấn nhau và không trùng lịch nền.
  2. **Lần 2 (Ngay trước khi xác nhận lưu ở giai đoạn UI):** UI/Coordinator gọi `validateProposalConflicts(...)` với dữ liệu mới nhất từ DB; nếu phát hiện bất kỳ xung đột mới phát sinh, chặn lưu và trả chi tiết xung đột.

---

## 6. File thay đổi

### Tạo mới
- `lib/models/smart_timetable_proposal.dart`
- `lib/services/smart_scheduling_engine.dart`
- `test/g9_0_2_scheduling_engine_test.dart`
- `docs/g9_0_2_scheduling_engine_report.md`

### Chỉnh sửa
- `lib/services/schedule_conflict_service.dart` (bổ sung `ConflictType.scheduledSession`, `checkScheduledSessionConflict`, `validateProposalConflicts`; giữ nguyên `checkTaskConflict`).

---

## 7. Test và kết quả thực tế

1. **`dart analyze lib test`**
   - Kết quả: `No issues found!` (Exit code `0`).
2. **`flutter test test/g9_0_2_scheduling_engine_test.dart test/g9_0_1_data_foundation_test.dart test/timetable_import_test.dart test/phase6d_ai_timetable_test.dart test/phase7c_ai_study_plan_test.dart`**
   - Kết quả: **68/68 tests passed** (`All tests passed!`, Exit code `0`).
   - Toàn bộ các kịch bản bắt buộc trong `g9_0_2_scheduling_engine_test.dart` (không có lịch cố định, có lịch cố định, lịch riêng/hủy/bù theo ngày, lịch thi, deadline gần/không deadline, học một phần bằng `verifiedStudySeconds`, đã hoàn thành, đã có lịch cũ, không đủ giờ trống, tie-breaker cùng ưu tiên, không chồng lấn, qua ngày/ranh giới 23:59, giờ hiện tại/đổi ngày hệ thống, tính ổn định lặp lại và kiểm tra xung đột lần 2) đều pass 100%.
