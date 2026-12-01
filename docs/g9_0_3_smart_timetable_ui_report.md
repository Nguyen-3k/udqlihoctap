# G9.0.3 – SMART TIMETABLE UI REPORT
## ExamPilot – Giao diện đề xuất và xác nhận kế hoạch

**Nhánh làm việc:** `main`  
**Trạng thái:** Hoàn thành tích hợp Smart Timetable vào tab Lịch cá nhân (vẫn giữ nguyên 5 tab chính của ứng dụng, không tạo tab thứ 6).

---

## 1. Luồng UI & Trải nghiệm người dùng

1. **Khu vực Lịch thông minh trong tab Lịch (`PlanTab.calendar`):**
   - Nằm ngay trong tab Lịch cá nhân của `PlanScreen`, sử dụng `SmartTimetableSection` theo phong cách Material 3 đồng nhất của ExamPilot.
   - Hiển thị:
     - Tổng số buổi học đã được lên lịch (`activeSessions.length`).
     - Tổng thời lượng dự kiến (giờ/phút).
     - Số công việc chưa có lịch.
     - Danh sách chi tiết có thể mở rộng/thu gọn: các buổi `ScheduledStudySession` đã xác nhận theo ngày (cho phép xóa từng buổi) và danh sách công việc chưa có lịch.
     - Nút **Tạo kế hoạch thông minh**.
2. **Thiết lập kế hoạch (`SmartTimetableSetupDialog`):**
   - Người dùng chọn nhanh: khoảng ngày (`3 / 7 / 14 ngày tới`), giới hạn tối đa/ngày (`2–6 giờ`, mặc định lấy từ `UserProfile.dailyStudyLimitMinutes`), thời lượng mỗi buổi (`45 / 60 / 90 phút`), và tick chọn các công việc hợp lệ muốn đưa vào kế hoạch.
   - Nếu không có công việc hợp lệ, hiển thị thông báo rõ ràng và vô hiệu nút **Tạo đề xuất**.
3. **Xem trước & Chỉnh sửa (`SmartTimetablePreviewDialog`):**
   - Chạy `SmartSchedulingEngine.generateProposal(...)` hoàn toàn trong bộ nhớ (không ghi CSDL).
   - Hiển thị các buổi đề xuất nhóm theo ngày, khung giờ bắt đầu–kết thúc, công việc, môn học, thời lượng, lý do ưu tiên, danh sách công việc chưa xếp đủ thời lượng và cảnh báo xung đột.

---

## 2. Các màn hình / thành phần mới

- `SmartTimetableSection` (`lib/widgets/smart_timetable_section.dart`): Khối tổng quan và quản lý lịch thông minh nhúng trong tab Lịch cá nhân.
- `SmartTimetableSetupDialog` (`lib/widgets/smart_timetable_dialogs.dart`): Hộp thoại cấu hình đầu vào gọn nhẹ cho Smart Timetable.
- `SmartTimetablePreviewDialog` (`lib/widgets/smart_timetable_dialogs.dart`): Hộp thoại xem trước, chỉnh sửa, kiểm tra xung đột trực tiếp và xác nhận lưu đề xuất.
- `SmartTimetableSaveCoordinator` (`lib/services/smart_timetable_save_coordinator.dart`): Điều phối viên tải lại ngữ cảnh nền, tái kiểm tra xung đột/task/deadline và lưu nguyên tử trong một transaction.

---

## 3. Các thao tác người dùng hỗ trợ trên màn hình xem trước

- **Sửa một buổi:** Cho phép đổi ngày (`showDatePicker`), đổi giờ bắt đầu (`showTimePicker`) và đổi thời lượng trong giới hạn `[minSessionMinutes, maxSessionMinutes]` (tự tính lại `endTime`).
- **Xóa một buổi:** Gỡ buổi học khỏi danh sách đề xuất hiện tại.
- **Tạo lại đề xuất (`Tạo lại`):** Tạo bản đề xuất mới từ đầu; **không** tự động xóa hoặc ghi đè kế hoạch cũ đã xác nhận. Nếu có các buổi `smart_timetable` `planned` chưa khóa từ trước, người dùng phải tự tick xác nhận riêng tùy chọn *"Thay thế X buổi Smart Timetable cũ chưa khóa"*.
- **Hủy toàn bộ đề xuất (`Hủy`):** Đóng hộp thoại, không ghi bất kỳ dữ liệu nào.
- **Tái kiểm tra xung đột tức thì:** Sau mọi thao tác sửa/xóa/tạo lại/đổi tùy chọn thay thế, `ScheduleConflictService.validateProposalConflicts(...)` được gọi lại ngay để hiển thị cảnh báo từng thẻ và khóa nút **Xác nhận lưu** nếu còn xung đột.

---

## 4. Quy tắc xác nhận & Bảo toàn dữ liệu

Trước khi người dùng bấm **Xác nhận lưu**:
- Không ghi `ScheduledStudySession`.
- Không thay đổi `StudyTask`, `ClassSchedule`, `ClassScheduleOccurrence` hay `StudySession`.

Khi người dùng bấm **Xác nhận lưu** (`SmartTimetableSaveCoordinator.confirmAndSave`):
1. **Chống double-click:** Cờ `_isConfirming` khóa mọi cuộc gọi trùng lặp đồng thời.
2. **Tải lại dữ liệu nền mới nhất:** Đọc lại `tasks`, `fixedSchedules`, `occurrences`, `confirmedSessions`, `studySessions` trực tiếp từ Repository.
3. **Kiểm tra task & deadline:** Bảo đảm mỗi `taskId` vẫn tồn tại, chưa hoàn thành (`!isCompleted`), chưa quá hạn và giờ kết thúc buổi học không vượt `deadline` mới nhất.
4. **Kiểm tra lại xung đột:** Gọi `ScheduleConflictService.validateProposalConflicts(...)` với dữ liệu nền vừa tải lại và kiểm tra trùng ID.
5. **Lưu trong một transaction duy nhất:**
   - Lưu mới: `ScheduledSessionRepository.createSessionsBatch(...)` (transaction SQLite hoặc ghi nguyên tử trên Web).
   - Thay thế theo xác nhận riêng: `ScheduledSessionRepository.replaceAllSessions(...)` trong transaction.
   - Nếu lỗi phát sinh ở bất kỳ bước nào: transaction rollback hoàn toàn, không để lại kế hoạch nửa vời và hiển thị thông báo lỗi rõ ràng.

---

## 5. Kiểm tra xung đột

- **Lần 1 (Tạo đề xuất):** Thực hiện cuối `SmartSchedulingEngine.generateProposal`.
- **Lần 2 (Khi chỉnh sửa trên Preview):** Tự động chạy lại sau mỗi lần sửa ngày/giờ/thời lượng hoặc xóa buổi.
- **Lần 3 (Ngay khi bấm Xác nhận lưu):** Tải lại dữ liệu nền mới nhất từ DB/Repository và chạy lại `validateProposalConflicts` để chặn lưu nếu lịch nền thay đổi hoặc task bị xóa/hoàn thành trong lúc xem trước.

---

## 6. File thay đổi

### Tạo mới
- `lib/services/smart_timetable_save_coordinator.dart`
- `lib/widgets/smart_timetable_dialogs.dart`
- `lib/widgets/smart_timetable_section.dart`
- `test/g9_0_3_smart_timetable_ui_test.dart`
- `docs/g9_0_3_smart_timetable_ui_report.md`

### Chỉnh sửa
- `lib/screens/plan_screen.dart` (tích hợp `SmartTimetableSection` vào `PlanTab.calendar` và luồng mở `SmartTimetableSetupDialog` → `SmartTimetablePreviewDialog`).
- `lib/screens/app_shell.dart` (khởi tạo `ScheduledSessionRepository` + `SmartTimetableSaveCoordinator`, đồng bộ `_scheduledSessions`, truyền vào `BackupService` và `PlanScreen`).

---

## 7. Test và kết quả thực tế

1. **`dart analyze lib test`**
   - Kết quả: `No issues found!` (Exit code `0`).
2. **`flutter test test/g9_0_3_smart_timetable_ui_test.dart test/g9_0_2_scheduling_engine_test.dart test/g9_0_1_data_foundation_test.dart test/widget_test.dart`**
   - Kết quả: **30/30 tests passed** (`All tests passed!`, Exit code `0`), bao gồm đầy đủ các kịch bản trong `g9_0_3_smart_timetable_ui_test.dart`:
     - Mở & đóng thiết lập, tạo đề xuất & Hủy -> 0 lượt ghi CSDL.
     - Sửa thời lượng/khung giờ buổi đề xuất (tự kiểm tra xung đột lại), xóa buổi, tạo lại đề xuất & xác nhận lưu.
     - Không đủ giờ trống & không có task hợp lệ.
     - Chống bấm xác nhận 2 lần đồng thời -> không chèn trùng.
     - Lịch nền thay đổi, task bị xóa hoặc hoàn thành trước khi xác nhận -> chặn lưu hoàn toàn.
     - Lỗi transaction lưu -> rollback sạch, không để lại kế hoạch nửa vời.
     - `widget_test.dart` xác nhận `ExamPilotApp` khởi động bình thường trên cả SQLite và Web Preview với đủ 5 tab.
