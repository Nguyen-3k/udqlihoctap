# EXAMPILOT – FIX LIVE PROPOSAL MULTI-TURN EDITING REPORT

Ngày thực hiện: 2026-12-01  
Nhánh làm việc: `main` (`C:\Flutter PJ\exampilot`)

---

## 1. Nguyên nhân gốc (Root Cause)

1. **Lập lịch lại từ đầu bị chặn bởi `remainingToPlan == 0` của task**:
   - Khi proposal ban đầu đã phân bổ hết `estimatedMinutes` của task (ví dụ 2 buổi x 60 phút = 120 phút), lúc người dùng nói `"Thêm hai buổi nữa."`, hệ thống trước đây gọi lại `SmartSchedulingEngine.generateProposal(...)` từ đầu với `estimatedMinutes = 120`.
   - Trong `SmartSchedulingEngine`, vòng lặp `while (i < intervals.length && item.remainingToPlan > 0)` dừng ngay sau 2 buổi khi `remainingToPlan` chạm `0`, khiến kết quả vẫn chỉ có 2 buổi thay vì 4 buổi.
2. **Chưa chỉnh sửa tăng dần (incremental edit) trên `lastPendingMessage.proposal`**:
   - Chưa giữ các buổi hiện có trong proposal đang chờ xác nhận làm lịch nền tạm thời khi xếp thêm buổi mới, chưa tách riêng các buổi tuần hiện tại để dời sang tuần sau, và chưa cô lập các buổi của môn được yêu cầu tăng thời lượng khỏi các môn khác.
3. **Thiếu khớp cụm `"tăng thêm thời gian"` trong `isPlanIntent` & bảo toàn `pendingSubjectDraft`/`pendingTaskDraft`**:
   - Khi chỉnh sửa proposal qua nhiều lượt, các bản nháp `Subject`/`Task` chưa lưu cần được giữ nguyên tới lúc người dùng bấm **Xác nhận lưu lịch** một lần duy nhất.

---

## 2. Cách khắc phục

Đã bổ sung `_tryEditLiveProposal` trong [lib/services/ai/exam_pilot_ai_assistant_service.dart](file:///c:/Flutter%20PJ/exampilot/lib/services/ai/exam_pilot_ai_assistant_service.dart#L1134-L1520) (sử dụng duy nhất `SmartSchedulingEngine`, không tạo hệ thống lập lịch thứ hai):

1. **Thêm buổi (`"Thêm hai buổi nữa"`, `"Thêm 2 buổi vào tuần sau"`, `"Cho tôi học thêm một buổi tối thứ 6"`)**:
   - Giữ nguyên toàn bộ `proposedSessions` hiện có trong `lastPendingMessage.proposal`.
   - Đưa các buổi hiện có vào `confirmedScheduledSessions` tạm thời của `SmartSchedulingEngine` để tránh trùng giờ, nâng ngân sách lập lịch tạm của task thêm `addCount * 60` phút (không sửa task thật trong DB), hỗ trợ lọc thứ cụ thể (`thứ 2`..`Chủ nhật`) hoặc tuần sau.
   - Ghép các buổi mới (cấp ID duy nhất) vào proposal hiện tại, giữ nguyên `pendingSubjectDraft` & `pendingTaskDraft`, và báo rõ số buổi đã thêm / số buổi thiếu khung giờ trống.
   - Nếu không tìm được khung giờ nào, **giữ nguyên proposal cũ** thay vì làm mất.
2. **Chuyển lịch sang tuần sau (`"Tuần này tôi bận, chuyển những buổi còn lại sang tuần sau"`)**:
   - Tách các buổi trong tuần hiện tại (`scheduledDate < nextMondayKey`) khỏi các buổi đã ở tuần sau, gọi `SmartSchedulingEngine` với `startOffsetDays = (8 - now.weekday).clamp(1, 7)` và `horizonDays = 7` (tôn trọng lịch cố định, `PersonalTimeBlock`, `confirmedSessions` và không tự ý sửa `task.deadline`).
   - Nếu không có khung giờ hợp lệ ở tuần sau, giữ nguyên proposal cũ và giải thích rõ.
3. **Tăng thời lượng theo môn (`"Tăng thêm thời gian cho môn..."`)**:
   - Chỉ tính lại các buổi thuộc môn mục tiêu với `preferredSessionMinutes = 90` và phần thời lượng cộng thêm, giữ nguyên hoàn toàn các buổi của môn khác trong `lastPendingMessage.proposal`.
4. **Giữ nguyên luồng xác nhận một lần**:
   - Người dùng chỉnh sửa nhiều lượt liên tiếp không cần xác nhận từng bước, không ghi DB trước khi bấm **Xác nhận lưu lịch**, và chỉ cần bấm **Xác nhận lưu lịch** một lần cuối để `SmartTimetableSaveCoordinator` lưu nguyên tử toàn bộ `Subject` + `StudyTask` + `ScheduledStudySession`s.

---

## 3. Các file đã sửa

- [lib/services/ai/exam_pilot_ai_assistant_service.dart](file:///c:/Flutter%20PJ/exampilot/lib/services/ai/exam_pilot_ai_assistant_service.dart): Bổ sung `_tryEditLiveProposal` và từ khóa `'tang them thoi gian'` trong `isPlanIntent`.
- [test/flexible_scheduling_and_ai_assistant_test.dart](file:///c:/Flutter%20PJ/exampilot/test/flexible_scheduling_and_ai_assistant_test.dart): Bổ sung nhóm `9I. Live Proposal Multi-Turn Editing` (kiểm tra chuỗi 2 -> 4 buổi -> chuyển tuần sau -> 0 trùng giờ; tăng thời lượng cô lập 1 môn; bảo toàn proposal khi thao tác thất bại; xác nhận lưu 1 lần giữ đủ `Subject`/`Task` draft; không lưu trước khi xác nhận).

---

## 4. Kết quả kiểm thử

| Kiểm tra | Kết quả | Chi tiết |
| --- | --- | --- |
| `dart analyze lib test` | **PASS** | 0 errors, 0 warnings (7 `info` lints) |
| `flutter test test/flexible_scheduling_and_ai_assistant_test.dart` | **PASS (48/48)** | Bao gồm nhóm `9I` (live proposal multi-turn editing) |
| `flutter test test/subject_task_auto_creation_and_overdue_test.dart` | **PASS (6/6)** | Auto-create Subject/Task & Overdue Center |
| `flutter test test/g9_0_2_scheduling_engine_test.dart` | **PASS (16/16)** | High-Utilization & Scheduling Engine |
| `flutter test test/g9_0_3_smart_timetable_ui_test.dart` | **PASS (7/7)** | Smart Timetable UI & `SaveCoordinator` |
| `flutter test test/g9_0_4_study_timer_integration_test.dart` | **PASS (5/5)** | Study Timer integration |

---

## 5. Tuân thủ giới hạn

- Không tạo hệ thống lập lịch thứ hai, không thay đổi OCR, không deploy Supabase, không gọi Gemini Production, không xuất APK, không commit/push Git và không tạo branch mới.
