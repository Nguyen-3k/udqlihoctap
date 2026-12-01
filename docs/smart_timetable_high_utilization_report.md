# SMART TIMETABLE HIGH-UTILIZATION SCHEDULING REPORT

Ngày thực hiện: 2026-12-01  
Nhánh làm việc: `main` (`C:\Flutter PJ\exampilot`)  
Tham chiếu: [ai_assistant_final_audit_report.md](file:///c:/Flutter%20PJ/exampilot/docs/ai_assistant_final_audit_report.md), [ai_assistant_relaxed_configuration_report.md](file:///c:/Flutter%20PJ/exampilot/docs/ai_assistant_relaxed_configuration_report.md)

---

## 1. Rà soát thuật toán `SmartSchedulingEngine`

### Phát hiện từ code hiện hữu ([lib/services/smart_scheduling_engine.dart](file:///c:/Flutter%20PJ/exampilot/lib/services/smart_scheduling_engine.dart))
1. **Candidate slots (`_buildFreeIntervalsForDay`)**:
   - Đã cắt thời gian quá khứ trong ngày hiện tại (`now + leadTimeMinutes`), loại bỏ toàn bộ `ClassSchedule`, `ClassScheduleOccurrence` (có hỗ trợ cancelled/override), `PersonalTimeBlock`, `confirmedScheduledSessions`, legacy scheduled `StudyTask`, và active `StudySession`.
   - Đã áp dụng ngân sách ngày `dayRemainingBudget[dateKey] = max(0, config.maxDailyStudyMinutes - existingStudyMinutesToday)`.
2. **Vòng lặp phân bổ & điều kiện dừng**:
   - Một task đã có thể phân bổ nhiều buổi liên tiếp trong ngày và xuyên nhiều ngày cho tới khi `remainingToPlan <= 0`, chạm `dayCutoffMinute` (deadline/giờ thi), hoặc đủ `requestedSessionCount` (nếu có).
3. **Điểm nghẽn làm giảm tỷ lệ lấp đầy (utilization) trong `_chooseSessionDuration`**:
   - Khi `remainingToPlan > maxAllowed`, `_chooseSessionDuration` luôn trả về `preferredSessionMinutes` (60 phút) ngay cả khi `maxSessionMinutes` cho phép tới 90 phút.
   - Ví dụ: với slot 90 phút (`19:00–20:30`) hoặc 100 phút (`20:45–22:25`) và `breakGapMinutes = 15`, chọn 60 phút sẽ để lại 15–25 phút (`< minSessionMinutes = 30`), làm lãng phí 30–40 phút/slot (tỷ lệ sử dụng chỉ đạt 60%–66.7%). Tương tự khi `dailyBudgetLeft` còn 75–85 phút.

---

## 2. Cải tiến đã triển khai trong `SmartSchedulingEngine`

Cập nhật `_chooseSessionDuration` tại [lib/services/smart_scheduling_engine.dart#L484-L526](file:///c:/Flutter%20PJ/exampilot/lib/services/smart_scheduling_engine.dart#L484-L526):
- Khi `remainingToPlan > maxAllowed`, bắt đầu với `chosen = min(config.preferredSessionMinutes, maxAllowed)`.
- Kiểm tra phần dư sau `chosen + breakGapMinutes` trong slot hiện tại (`slotLeftAfterPreferred`) và phần dư ngân sách ngày (`budgetLeftAfterPreferred`).
- Nếu một trong hai phần dư `< config.minSessionMinutes` (không đủ đặt thêm 1 buổi tối thiểu), mở rộng `chosen` lên `maxAllowed` (vẫn bị chặn bởi `min(config.maxSessionMinutes, availableInSlot, dailyBudgetLeft)`), giúp tận dụng 80%–100% khung giờ thực tế mà không tạo buổi giả và vẫn giữ quy tắc tránh phần dư task `< minSessionMinutes`.
- Giữ nguyên toàn bộ `ScheduleConflictService.validateProposalConflicts`, Preview, chỉnh sửa proposal, `SmartTimetableSaveCoordinator` và cơ chế explicit confirmation.

---

## 3. Kết quả chi tiết các test High-Utilization (`G9.0.2-HU`)

File kiểm thử: [test/g9_0_2_scheduling_engine_test.dart](file:///c:/Flutter%20PJ/exampilot/test/g9_0_2_scheduling_engine_test.dart)

| Test Case | Kịch bản kiểm tra | Số buổi tạo ra | Tổng phút phân bổ | Phút chưa xếp | Tỷ lệ sử dụng / Ràng buộc | Kết luận |
| --- | --- | --- | --- | --- | --- | --- |
| `G9.0.2-HU 1` | Một task 300 phút, deadline 09/12, nhiều khung giờ trống | >= 4 buổi | `300` | `0` | 100% nhu cầu task, mỗi buổi 30–90p, <= 240p/ngày | **PASS** |
| `G9.0.2-HU 2` | Ba task deadline khác nhau (`03/12`, `05/12`, `08/12`, tổng 540p) | Nhiều buổi | `540` | `0` | Ưu tiên task `03/12` trước, mỗi task đủ 180p trước deadline | **PASS** |
| `G9.0.2-HU 3` | Khối lượng 600p vượt thời gian khả dụng 380p (2 ngày x (90p + 100p)) | `4` buổi | `360` | `240` | Tỷ lệ sử dụng `360 / 380 = 94.7%` (>= 80%), báo phần dư rõ ràng | **PASS** |
| `G9.0.2-HU 4` | Task 300p đã học thực tế 120p (`verifiedStudySeconds`) | Nhiều buổi | `180` | `0` | Chỉ phân bổ đúng 180p còn lại | **PASS** |
| `G9.0.2-HU 5` | Có `confirmedSessions` (60p), `ClassSchedule`, `PersonalTimeBlock` | Nhiều buổi | `240` | `0` | 0 xung đột, ngày 01/12 <= `180p` (`240 - 60`), không đụng lịch đã lưu | **PASS** |

---

## 4. Kết quả kiểm thử hồi quy toàn diện

| Lệnh kiểm tra | Kết quả | Kết luận |
| --- | --- | --- |
| `dart analyze lib test` | 0 errors, 0 warnings (6 info lints tại `exam_pilot_ai_assistant_service.dart`) | **PASS** |
| `flutter test test/g9_0_2_scheduling_engine_test.dart` | `16/16` tests passed (11 test gốc + 5 test `G9.0.2-HU`) | **PASS** |
| `flutter test test/g9_0_3_smart_timetable_ui_test.dart` | `7/7` tests passed | **PASS** |
| `flutter test test/flexible_scheduling_and_ai_assistant_test.dart` | `34/34` tests passed | **PASS** |
| `flutter test test/g9_0_4_study_timer_integration_test.dart` | `5/5` tests passed | **PASS** |

---

## 5. Ràng buộc tuân thủ

- Không chỉ sửa Gemini prompt — đã sửa trực tiếp thuật toán phân bổ trong `SmartSchedulingEngine`.
- Không triển khai Production, không chạy migration Production, không gọi Gemini Production, không build APK và không commit/push Git.
