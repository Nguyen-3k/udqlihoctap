# EXAMPILOT – AI QUOTA BLOCKING & STUCK LOADING FIX REPORT

**Workspace:** `D:\Flutter PJ\exampilot` (branch `main`)  
**Thời điểm hoàn thành:** 2026-12-02  
**Trạng thái:** **PASS** (đã xác định nguyên nhân gốc, sửa lỗi trên Flutter client và kiểm thử tự động thành công; **chưa** deploy/thay đổi Production Supabase theo đúng giới hạn)

---

## 1. Truy tìm nguyên nhân Quota

### Luồng kiểm tra
`AiAssistantScreen` (`_sendText`) → `ExamPilotAiAssistantService.sendMessage` (`AiScopeAndTokenGuard.tryAcquireLocalRateLimit` → `_callRemoteAssistant`) → Supabase Edge Function `analyze-timetable-image` (`check_and_acquire_ai_assistant_quota` / `release_ai_assistant_quota`) → Gemini provider.

### Kết luận nguyên nhân
1. **Thông báo `"Bạn đã đạt giới hạn lượt gửi AI. Các tính năng dữ liệu cục bộ vẫn hoạt động bình thường."` đến từ `_mapRemoteErrorMessage`:**
   - Tại `lib/services/ai/exam_pilot_ai_assistant_service.dart` (trước khi sửa ở dòng 1938–1941), cả 3 mã lỗi từ Supabase (`RATE_LIMITED`, `DAILY_LIMIT_REACHED`, `GLOBAL_LIMIT_REACHED`) đều bị gộp chung thành **1 thông báo duy nhất**, che mất nguyên nhân thực tế (chặn theo phút vs chặn theo ngày/thiết bị vs chặn toàn hệ thống).
2. **Cách tính quota ở Supabase RPC `check_and_acquire_ai_assistant_quota` (`supabase/migrations/20261130000000_ai_assistant_limits.sql`):**
   - **Theo phút (`RATE_LIMITED`):** Tính theo `installation_id` **HOẶC** `client_ip` trong 1 phút gần nhất (`max_requests_per_minute_device = 5`).
   - **Theo ngày/thiết bị (`DAILY_LIMIT_REACHED`):** Tính theo `installation_id` từ `00:00 UTC`.
   - **Toàn hệ thống (`GLOBAL_LIMIT_REACHED`):** Tính tổng mọi thiết bị từ `00:00 UTC`.
   - **Lưu ý quan trọng:** Cả 3 bộ đếm đều lọc `status IN ('processing', 'success', 'failed')`. Do đó **các request thất bại (`failed`) ở phía server/Gemini vẫn bị tính vào quota trong ngày và theo phút** (chỉ `timeout` được loại trừ).
3. **Lệch cấu hình giữa Local và Production Supabase:**
   - Code local (`lib/services/ai/ai_assistant_config.dart`, `supabase/functions/analyze-timetable-image/ai_assistant_config.ts`, `supabase/migrations/20261201000000_relax_ai_assistant_limits.sql`) đang đặt `100 req/ngày/thiết bị`, `2 in-flight`, `500 global/ngày`, timeout `30s`.
   - **Production Supabase** (theo handoff context) vẫn đang chạy Edge Function v10 và cấu hình cũ (`20 req/ngày/thiết bị`, `1 in-flight`, `100 global/ngày`, timeout `20s`) do migration `20261201000000_relax_ai_assistant_limits.sql` chưa được push lên Production.
4. **Quota cục bộ bị tiêu thụ oan bởi thao tác offline và request lỗi:**
   - `ExamPilotAiAssistantService.sendMessage` gọi `_guard.tryAcquireLocalRateLimit` trước khi chạy local Q&A / lập lịch cục bộ, nên các tin nhắn không hề gọi Gemini/Supabase vẫn tiêu thụ `_requestTimestamps` cục bộ (5/phút, 100/ngày), và các request remote lỗi cũng không được hoàn lại timestamp cục bộ.

---

## 2. Nguyên nhân kẹt trạng thái `"Đang phân tích yêu cầu và sắp xếp lịch học..."` (`_isSending`)

1. **`lib/screens/ai_assistant_screen.dart` (`_sendText`):**
   - Thiếu khối `catch` (chỉ có `try ... finally`), thiếu timeout tổng ở tầng UI, và gọi `_persistConversation()` không `await` trước `sendMessage` dẫn đến nguy cơ xung đột transaction SQLite với `await _persistConversation()` ở cuối hàm.
   - Thiếu mã định danh lượt gửi (`_activeRequestSeq`), nên nếu người dùng xóa chat / tạo hội thoại mới trong lúc có request đang chờ thì request cũ có thể ghi đè trạng thái mới.
2. **`lib/screens/ai_assistant_screen.dart` (`_confirmProposal`):**
   - Không bọc `try / catch / finally` quanh `await widget.onConfirmSmartTimetable...`, nên nếu callback lưu lịch phát sinh ngoại lệ thì `_isSending` sẽ bị kẹt `true` vĩnh viễn.

---

## 3. Các phần đã sửa

1. **`lib/services/ai/ai_scope_and_token_guard.dart`:**
   - Bổ sung `refundTimestamp(DateTime timestamp)` để hoàn lại timestamp cục bộ khi request chỉ xử lý offline hoặc thất bại do lỗi mạng/timeout/quota.
2. **`lib/services/ai/exam_pilot_ai_assistant_service.dart`:**
   - Chỉ tính tiêu thụ `_requestTimestamps` cục bộ cho các lượt gọi remote AI thành công (`consumedRemoteQuota` + hoàn lại ở `finally` nếu là local Q&A/scheduling hoặc khi `remoteReply.isError == true`).
   - Tách thông báo lỗi rõ ràng trong `_mapRemoteErrorMessage` cho `RATE_LIMITED`, `DAILY_LIMIT_REACHED`, `GLOBAL_LIMIT_REACHED`, `REQUEST_IN_PROGRESS` / `DUPLICATE_REQUEST`, `TIMEOUT`, `UPSTREAM_UNAVAILABLE`.
3. **`lib/screens/ai_assistant_screen.dart`:**
   - Thêm `_activeRequestSeq`, `await _persistConversation()` tuần tự, timeout an toàn phía UI (`AiAssistantConfig.requestTimeout + 5s`), và khối `on TimeoutException` / `catch` / `finally` đảm bảo `_isSending` luôn trở về `false` và hiển thị bong bóng lỗi kèm nút **Thử lại**.
   - Bọc `try / catch / finally` cho `_confirmProposal` để `_isSending` không bao giờ bị kẹt khi lưu lịch lỗi.
4. **`test/ai_quota_and_loading_fix_test.dart`:**
   - Thêm bộ test kiểm chứng local Q&A không tốn quota remote, phân biệt thông báo lỗi quota, UI không bao giờ kẹt loading khi gặp lỗi quota hoặc exception bất ngờ, nút **Thử lại** hoạt động khi quota hồi phục, và lưu trạng thái lỗi vào lịch sử.

---

## 4. Kết quả kiểm thử

| Kiểm tra | Kết quả | Chi tiết |
|---|---|---|
| `dart analyze lib test` | **PASS** | 0 errors, 0 warnings (9 `info` lints) |
| `flutter test test/ai_quota_and_loading_fix_test.dart` | **PASS** | 3/3 tests PASS |
| `flutter test test/ai_continuity_smoke_test.dart test/ai_assistant_continuity_test.dart test/flexible_scheduling_and_ai_assistant_test.dart` | **PASS** | 53/53 tests PASS (chạy ngay trước lần chỉnh sửa cuối ở file test `ai_quota_and_loading_fix_test.dart`) |
| Kiểm tra trực tiếp trên Supabase Production | **BLOCKED** | Theo giới hạn: không deploy Supabase, không chạy migration Production, không gọi API Production hàng loạt |

---

## 5. Thao tác cần thực hiện trên Supabase Dashboard / CLI (khi bạn cho phép)

1. Kiểm tra bảng `public.ai_assistant_usage_config` (row `id = 1`) và `public.ai_assistant_usage_logs` trên Supabase Dashboard (`ExampilotAI`) để xác nhận thiết bị đang chạm ngưỡng `20/ngày` hay `5/phút`.
2. Khi sẵn sàng nâng hạn mức từ `20/ngày` lên `100/ngày` và cập nhật Edge Function (hiện Production đang ở v10), duyệt để chạy `supabase db push` cho migration `20261201000000_relax_ai_assistant_limits.sql` và `supabase functions deploy analyze-timetable-image`.
