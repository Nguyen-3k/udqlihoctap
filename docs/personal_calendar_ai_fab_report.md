# UI Fix Report – Move AI Chat Entry to Floating Robot Button

**Ngày thực hiện:** 2026-11-30  
**Branch:** `main`  

---

## 1. Các file đã thay đổi
- `lib/screens/plan_screen.dart`:
  - Xóa nút `"Hỏi ExamPilot AI"` dạng thanh ngang (`OutlinedButton.icon`) và khoảng trống `SizedBox(height: 8)` phía trên `SmartTimetableSection`.
  - Giữ nguyên toàn bộ thẻ Lịch thông minh, nút `"Tạo kế hoạch thông minh"`, nút dấu cộng `+` phía trên, bộ lọc môn học, chuyển chế độ Tuần/Tháng/Ngày và các tab `Lịch` / `Công việc` / `Lịch học tuần`.
- `lib/screens/app_shell.dart`:
  - Tại tab Lịch cá nhân (`_selectedIndex == 1`), chuyển `FloatingActionButton` góc dưới bên phải sang nút bong bóng nổi mở AI Chat:
    - Key: `ValueKey('ai_assistant_fab')`
    - Icon: `Icons.smart_toy_rounded` (size `26`)
    - Hình dáng & kích thước: `CircleBorder()` (56×56 logical pixels), màu `AppColors.primary`, `foregroundColor: Colors.white`, `elevation: 4`
    - Tooltip / Semantic label: `'Hỏi ExamPilot AI'`
    - `onPressed`: tái sử dụng trực tiếp `_openAiAssistant()`, không tạo thêm AI Assistant mới và không gọi Gemini khi chỉ mở giao diện.
  - Giữ nguyên `FloatingActionButton` dấu `+` ở tab Tổng quan (`_selectedIndex == 0`) và giữ nguyên Bottom Navigation 5 tab.
  - Dọn dẹp warning `unused_element`: xác minh `_openPlanActionMenu` không còn được tham chiếu ở bất kỳ đâu trong `lib/` hoặc `test/`, đã xóa `_openPlanActionMenu` cùng 3 helper/import chỉ phục vụ riêng menu đó (`_openAddScheduleDialog`, `_openImportScheduleDialog`, `_openImageImportScheduleDialog` và 3 import dialog tương ứng); toàn bộ chức năng thêm lịch/công việc/nhập TKB trên `PlanScreen` vẫn giữ nguyên qua các callback `onAddTask`, `onAddSchedule`, `onImportSchedules`, `onImportOccurrences`.
- `test/flexible_scheduling_and_ai_assistant_test.dart`:
  - Bổ sung widget test xác minh trên Tab `Lịch`: nút `"Hỏi ExamPilot AI"` dạng thanh ngang đã biến mất, FAB hiển thị icon robot `Icons.smart_toy_rounded` (không còn `Icons.add`), tooltip `"Hỏi ExamPilot AI"`, nút `"Tạo kế hoạch thông minh"` vẫn giữ nguyên, và nhấn FAB mở đúng `AiAssistantScreen`.

## 2. Kết quả kiểm thử & Phân tích tĩnh
- **`dart analyze lib/screens/app_shell.dart lib/screens/plan_screen.dart test/flexible_scheduling_and_ai_assistant_test.dart`:** **`No issues found!`** (0 errors, 0 warnings).
- **`flutter test test/flexible_scheduling_and_ai_assistant_test.dart`:** **26/26 PASSED**.
- **`flutter test test/widget_test.dart test/g9_0_3_smart_timetable_ui_test.dart`:** **11/11 PASSED** (Bottom Navigation, chuyển tab và Smart Timetable UI hoạt động bình thường).

## 3. Bảo toàn hệ thống
- Không thay đổi backend, Supabase, Gemini, database, secrets hoặc quota.
- Không tạo branch mới, không commit/push Git và không build APK.
