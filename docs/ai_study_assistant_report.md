# Báo cáo triển khai: ExamPilot AI Assistant & Flexible Study Scheduling

## 1. Tóm tắt kiến trúc đã triển khai

- **Local-first & An toàn dữ liệu:** Toàn bộ dữ liệu học tập (`StudyTask`, `Subject`, `ClassSchedule`, `ClassScheduleOccurrence`, `ScheduledStudySession`, `StudySession`, `StudyAvailabilityConfig`, `PersonalTimeBlock`) được lưu cục bộ trên SQLite (`DatabaseHelper` v14) và đồng bộ trên Web Preview (`FlexibleScheduleStorage`).
- **Tái sử dụng lõi G9.0:** `ExamPilotAiAssistantService` và `PlanScreen` dùng chung một `SmartSchedulingEngine`, `ScheduleConflictService`, `ClassScheduleResolver`, `SmartTimetableSaveCoordinator` và `ScheduledSessionProgressService` — không tạo engine song song.
- **Xác nhận trước khi ghi:** AI Assistant chỉ tạo bản nháp (`SmartTimetableProposal` hoặc `AiBusyBlockDraft`), tuyệt đối không tự động ghi vào SQLite/WebStorage khi người dùng chưa bấm xác nhận.

## 2. Database & Migration (SQLite v14 + Web Preview)

- Cập nhật `lib/database/database_helper.dart`:
  - Nâng `databaseVersion` từ `13` lên `14`.
  - Thêm bảng `study_availability` (lưu cấu hình Sáng/Chiều/Tối, ngày được phép học, giới hạn phút/ngày, thời gian nghỉ giữa buổi, giờ kết thúc muộn nhất).
  - Thêm bảng `personal_time_blocks` (lưu các khoảng thời gian bận cá nhân theo ngày `YYYY-MM-DD`, `start_time`, `end_time`, `title`, `note`).
  - Hỗ trợ cả `_onCreate` (cài mới) và `_onUpgrade` (`oldVersion < 14`).
- Tạo tầng lưu trữ Web Preview tương thích trong `lib/services/flexible_schedule_storage.dart`, `flexible_schedule_storage_stub.dart`, `flexible_schedule_storage_web.dart` và `lib/repositories/flexible_schedule_repository.dart`.
- Mở rộng `lib/services/backup_service.dart` để sao lưu và khôi phục `studyAvailability` và `personalTimeBlocks`, giữ tương thích ngược với các file backup cũ.

## 3. Flexible Study Scheduling (Thời gian học linh hoạt & Khoảng bận cá nhân)

- **`StudyAvailabilityConfig` (`lib/models/study_availability_config.dart`):**
  - Buổi Sáng mặc định `06:00–11:30`, Buổi Chiều mặc định `13:00–17:30`, Buổi Tối mặc định `18:30–22:30`.
  - Cho phép bật/tắt từng buổi, chỉnh giờ bắt đầu/kết thúc, chọn các ngày trong tuần (`allowedWeekdays`), giới hạn phút học/ngày (`maxDailyStudyMinutes`), khoảng nghỉ giữa buổi (`breakGapMinutes`).
- **`PersonalTimeBlock` (`lib/models/personal_time_block.dart`):**
  - Tách biệt hoàn toàn khỏi `ClassSchedule` / `ClassScheduleOccurrence`.
- **Tích hợp vào lập lịch & kiểm tra xung đột:**
  - `SmartSchedulingEngine` và `ScheduleConflictService` (`ConflictType.personalTimeBlock`) tự động tránh các khoảng bận cá nhân, tôn trọng các buổi học được bật và `allowedWeekdays`.
  - `SmartTimetableSaveCoordinator` (`SmartTimetableFreshContext.personalTimeBlocks`) kiểm tra lại xung đột trước khi lưu xác nhận.
- **Giao diện cài đặt (`lib/widgets/study_availability_section.dart`):**
  - Tích hợp trong `ProfileScreen` (tab Cá nhân): bật/tắt & chỉnh giờ Sáng/Chiều/Tối, chọn ngày học trong tuần, chỉnh giới hạn ngày/nghỉ giữa buổi, và thêm/xóa khoảng thời gian bận cá nhân.

## 4. ExamPilot AI Assistant (Chatbot tiếng Việt)

- **Giao diện riêng (`lib/screens/ai_assistant_screen.dart`, `lib/widgets/ai_proposal_card.dart`):**
  - Giữ nguyên 5 tab chính (`Tổng quan`, `Lịch`, `Môn học`, `Thống kê`, `Cá nhân`).
  - Mở trang `ExamPilot AI – Trợ lý học tập` từ nút lối tắt trên `OverviewScreen` và nút `Hỏi ExamPilot AI` trên `PlanScreen`.
  - Hỗ trợ gợi ý nhanh, xóa đoạn chat, thẻ xem trước & chỉnh sửa/xóa/tạo lại/xác nhận đề xuất `SmartTimetableProposal`, thẻ xác nhận thêm `PersonalTimeBlock` kèm cảnh báo trùng lịch đã xác nhận.
- **Hỏi đáp dữ liệu thật offline-first (`lib/services/ai/exam_pilot_ai_assistant_service.dart`):**
  - Tra cứu trực tiếp từ dữ liệu cục bộ (0 lượt gọi Gemini): công việc chưa xong & deadline gần nhất, lịch học hôm nay/ngày mai, giờ học còn thiếu trong mục tiêu tuần & Study Streak, thời gian học thực tế theo từng môn (`verifiedStudySeconds`), cấu hình thời gian học linh hoạt.
  - Hỗ trợ fallback gọi Supabase Edge Function `analyze-timetable-image` với `feature: 'ai_assistant'` cho các câu hỏi phức tạp khi online, và thông báo nhẹ nhàng khi offline/quá tải.

## 5. Lập lịch hội thoại & Làm rõ thông tin

- **Thêm khoảng bận qua hội thoại:** Hiểu câu tự nhiên như *"Chiều mai 14:00-16:30 mình bận họp nhóm"*, tạo `AiBusyBlockDraft` chờ người dùng bấm xác nhận.
- **Làm rõ thông tin mơ hồ:** Khi người dùng nói *"Chiều mai mình bận"* chưa rõ giờ, AI hỏi lại giờ cụ thể kèm gợi ý khung giờ đã cấu hình (ví dụ `13:00–17:30`) và ghi nhớ ngữ cảnh ngày/tiêu đề cho lượt trả lời tiếp theo.
- **Phát hiện xung đột lịch đã xác nhận:** Nếu khoảng bận trùng với `ScheduledStudySession` đã xác nhận, thẻ xác nhận hiển thị cảnh báo và gợi ý phương án thay thế.
- **Tạo/điều chỉnh kế hoạch học qua hội thoại:** Hiểu yêu cầu lập kế hoạch 5–7 ngày, lọc theo môn học hoặc ràng buộc như *"tránh buổi chiều"*, gọi `SmartSchedulingEngine` để trả về `SmartTimetableProposal` ngay trong chat.

## 6. Kiểm soát phạm vi (Scope Enforcement)

- Áp dụng 2 lớp:
  1. **App layer (`AiScopeAndTokenGuard.isOutOfScope`):** Chặn các chủ đề ngoài phạm vi (viết code, chứng khoán/crypto, chính trị, tin tức, nấu ăn/du lịch/giải trí, gian lận thi cử...) và từ chối lịch sự bằng tiếng Việt với **0 lượt gọi Gemini**.
  2. **Server layer (`AI_ASSISTANT_SYSTEM_PROMPT` trong `supabase/functions/analyze-timetable-image/ai_assistant_config.ts`):** Ràng buộc Gemini chỉ trả lời các nội dung học tập và ExamPilot.

## 7. Quản lý ngữ cảnh & Giới hạn Token / Rate / Chi phí

- **Cấu hình tập trung:**
  - Client: `lib/services/ai/ai_assistant_config.dart`.
  - Edge Function: `supabase/functions/analyze-timetable-image/ai_assistant_config.ts`.
  - Database migration: `supabase/migrations/20261130000000_ai_assistant_limits.sql`.
- **Các giới hạn được áp dụng:**
  - Độ dài tin nhắn người dùng: tối đa `800` ký tự.
  - Input tối đa: `4.000` tokens (tự động giữ 6 lượt gần nhất và tóm tắt các lượt cũ qua `AiScopeAndTokenGuard.trimAndSummarizeHistory`, đồng thời kiểm tra lại trên Edge Function).
  - Output tối đa: `800` tokens (`maxOutputTokens: 800` cho `ai_assistant`).
  - Rate limit: `5` req/phút/thiết bị, `20` req/ngày/thiết bị, `1` request in-flight/thiết bị (chống gửi trùng), `100` req/ngày toàn hệ thống.
  - Không lưu Gemini API key ở Flutter client (`GEMINI_API_KEY` chỉ nằm trên Supabase Secrets).

## 8. Kết quả kiểm thử & Phân tích tĩnh

- **`dart analyze lib test/flexible_scheduling_and_ai_assistant_test.dart`:** 0 errors, 0 warnings (chỉ còn 6 `info` lint).
- **`flutter test test/flexible_scheduling_and_ai_assistant_test.dart`:** **21/21 tests passed** (9A Chatbot & Scope/Token/Rate Limit, 9B Lập lịch hội thoại & Xác nhận, 9C Lịch linh hoạt & Backup/Restore, 9D Integration Audit 10 câu hỏi chatbot, lỗi HTTP 429/mạng không auto-retry & khoảng bận chồng lấn).
- **`flutter test test/g9_0_1_data_foundation_test.dart`:** **8/8 tests passed**.
- **`flutter test test/g9_0_2_scheduling_engine_test.dart`:** **11/11 tests passed**.
- **`flutter test test/g9_0_3_smart_timetable_ui_test.dart`:** **7/7 tests passed**.
- **`flutter test test/g9_0_4_study_timer_integration_test.dart`:** **5/5 tests passed**.
- **`flutter test test/backup_restore_test.dart`:** **21/21 tests passed**.
- **`flutter test test/overview_and_streak_test.dart test/statistics_test.dart test/widget_test.dart`:** **58/58 tests passed**.

## 9. Danh sách tệp chính đã tạo / cập nhật

- **Models & Storage:**
  - `lib/models/study_availability_config.dart`
  - `lib/models/personal_time_block.dart`
  - `lib/models/ai_assistant_models.dart`
  - `lib/models/smart_timetable_proposal.dart`
  - `lib/database/database_helper.dart`
  - `lib/services/flexible_schedule_storage.dart`, `flexible_schedule_storage_stub.dart`, `flexible_schedule_storage_web.dart`
  - `lib/repositories/flexible_schedule_repository.dart`
  - `lib/services/backup_service.dart`
- **Scheduling & Conflict:**
  - `lib/services/schedule_conflict_service.dart`
  - `lib/services/smart_scheduling_engine.dart`
  - `lib/services/smart_timetable_save_coordinator.dart`
- **AI Assistant Services:**
  - `lib/services/ai/ai_assistant_config.dart`
  - `lib/services/ai/ai_scope_and_token_guard.dart`
  - `lib/services/ai/exam_pilot_ai_assistant_service.dart`
- **UI & Navigation:**
  - `lib/widgets/study_availability_section.dart`
  - `lib/widgets/ai_proposal_card.dart`
  - `lib/screens/ai_assistant_screen.dart`
  - `lib/screens/profile_screen.dart`
  - `lib/screens/overview_screen.dart`
  - `lib/screens/plan_screen.dart`
  - `lib/screens/app_shell.dart`
- **Supabase Backend:**
  - `supabase/functions/analyze-timetable-image/ai_assistant_config.ts`
  - `supabase/functions/analyze-timetable-image/index.ts`
  - `supabase/migrations/20261130000000_ai_assistant_limits.sql`
- **Tests:**
  - `test/flexible_scheduling_and_ai_assistant_test.dart`
  - `test/g9_0_1_data_foundation_test.dart` (cập nhật kỳ vọng DB version >= 14)
  - `test/g9_0_2_scheduling_engine_test.dart` (cập nhật kỳ vọng giờ bắt đầu buổi chiều `13:00`)

## 10. Kết quả kiểm tra tích hợp & Sửa lỗi (Integration Audit)

### Các lỗi phát hiện và đã sửa trong giai đoạn kiểm tra tích hợp
1. **Cô lập Quota AI Assistant khỏi Quota OCR (`supabase/migrations/20261130000000_ai_assistant_limits.sql` & `supabase/functions/analyze-timetable-image/index.ts`):**
   - *Lỗi gốc:* `index.ts` dùng chung RPC `check_and_acquire_gemini_quota` và bảng `gemini_usage_logs` (`2 req/ngày` của OCR) cho cả `ai_assistant`, khiến AI Assistant có nguy cơ tiêu tốn hoặc bị chặn bởi hạn mức OCR.
   - *Cách sửa:* Tạo bảng `ai_assistant_usage_logs`, RPC `check_and_acquire_ai_assistant_quota` và `release_ai_assistant_quota` riêng (`5 req/phút/device`, `20 req/ngày/device`, `1 in-flight/device`, `100 req/ngày/global`); tách `index.ts` gọi RPC riêng cho `isAiAssistant`, kiểm tra `message` (`<= 800` ký tự) và `<= 4.000` input tokens **trước** khi acquire quota, tắt auto-retry (`maxRetriesPerModel = 0`) cho `ai_assistant` và sửa thông báo lỗi `MAX_TOKENS` (`800` output tokens).
2. **NLU tiếng Việt cho 10 câu kiểm thử (`lib/services/ai/exam_pilot_ai_assistant_service.dart`):**
   - *Lỗi gốc:* Chưa nhận diện đầy đủ các mẫu câu như *"Hôm nay tôi cần học những gì?"*, *"Tôi còn công việc nào chưa hoàn thành?"*, *"Hãy lập lịch học cho ngày mai"*, *"Ngày mai tôi đi chơi buổi chiều"*, *"Tối thứ Sáu tôi bận"* (chưa parse `thứ Hai..Chủ Nhật` theo ngày địa phương), *"Tôi muốn học SQL vào buổi tối"* và *"Chuyển phiên học này sang tối"*.
   - *Cách sửa:* Bổ sung từ khóa Q&A/kế hoạch/khoảng bận, bổ sung bộ phân giải thứ trong tuần (`_parseDateFromText`) và bộ lọc khung buổi ưu tiên (`vào buổi tối`/`sang tối`, `vào buổi sáng`/`sang sáng`, `vào buổi chiều`/`sang chiều`).
3. **Kiểm soát phạm vi ngoài luồng (`lib/services/ai/ai_scope_and_token_guard.dart`):**
   - *Lỗi gốc:* Các câu như *"Hãy kể một câu chuyện kinh dị"* hoặc *"Review bộ phim mới ra rạp tuần này"* có thể lọt qua bộ lọc cục bộ (do từ `"tuần"` trong whitelist hoặc thiếu từ khóa truyện/phim).
   - *Cách sửa:* Thu hẹp whitelist (`tuần này học|mục tiêu tuần|lịch tuần`), mở rộng blacklist (`kể.*chuyện|kinh dị|truyện|phim|rạp...`) và mặc định từ chối các câu `>= 12` ký tự không có từ khóa học tập/ExamPilot.
4. **An toàn `DeviceIdentityService` trong unit test / môi trường thiếu plugin (`lib/services/ai/exam_pilot_ai_assistant_service.dart`):**
   - *Cách sửa:* Bọc `getInstallationId()` trong `try/catch` với fallback an toàn để không làm gián đoạn luồng gọi hoặc kiểm thử HTTP.

### Trạng thái kiểm tra thực tế (Supabase & Gemini)
- **Supabase Edge Function & Migration:** Đã rà soát mã nguồn đầy đủ (`index.ts`, `ai_assistant_config.ts`, `20261130000000_ai_assistant_limits.sql`). **Chưa deploy lên Supabase Cloud và chưa chạy `supabase db push` / gọi Gemini thật qua mạng** (các kiểm thử HTTP 429 và mất mạng được xác minh bằng `MockClient`).
- **Những giới hạn còn tồn tại:**
  - Chưa thực hiện kiểm thử end-to-end với Gemini API thật trên Supabase Cloud (cần deploy Edge Function & apply migration `20261130000000_ai_assistant_limits.sql` lên dự án Supabase trước khi dùng tính năng AI online).
  - Trong `test/g9_0_4_study_timer_integration_test.dart`, test 1 có độ nhạy nhỏ với thời gian chờ 50ms khi chạy song song nhiều process SQLite FFI cùng lúc (chạy riêng đạt 5/5 passed).
  - Không build APK, không commit và không push Git theo đúng yêu cầu.

## 11. Chuẩn bị & Xác minh triển khai thực tế (Live Integration Verification)

### A. Kiểm tra trước khi triển khai
- **Migration `supabase/migrations/20261130000000_ai_assistant_limits.sql`:**
  - Không xóa hoặc sửa bảng `gemini_usage_config`, `gemini_usage_logs` hay các RPC của OCR (`check_and_acquire_gemini_quota`, `release_gemini_quota`, `get_device_gemini_quota`).
  - Dùng `CREATE TABLE IF NOT EXISTS`, `INSERT ... ON CONFLICT (id) DO NOTHING`, `CREATE INDEX IF NOT EXISTS`, `CREATE OR REPLACE FUNCTION` nên an toàn và idempotent (không phá hủy dữ liệu khi chạy lại).
  - Đã bổ sung `get_device_ai_assistant_quota`, `GRANT ALL ... TO service_role`, `REVOKE ALL ... FROM PUBLIC, anon, authenticated` và `GRANT EXECUTE ... TO service_role` khớp hoàn toàn với mô hình phân quyền của migration OCR.
- **Edge Function `supabase/functions/analyze-timetable-image/index.ts` & `ai_assistant_config.ts`:**
  - Phân tách rõ `feature === "ai_assistant"` với luồng OCR (`timetable_analysis`, `exam_schedule`, `subject_list`, `study_plan`).
  - `get_quota` hỗ trợ kiểm tra riêng `get_device_ai_assistant_quota` khi `feature === "ai_assistant"`.
  - `verify_jwt = false` trong `supabase/config.toml` tương thích với mô hình local-first của ExamPilot.
  - Đã quét `lib/**/*.dart`: không tồn tại Gemini API key hoặc `SERVICE_ROLE` key trong mã nguồn Flutter.
- **Công cụ triển khai cục bộ:** `supabase` CLI hiện chưa được cài đặt trên máy (`supabase` command not found), và chưa có thao tác deploy/apply lên Supabase Cloud.

### B. Hướng dẫn áp dụng Migration & Deploy Edge Function an toàn (thực hiện khi được phép)
1. **Kiểm tra trạng thái migration trước khi áp dụng (không reset DB, không xóa dữ liệu):**
   ```bash
   npx supabase login
   npx supabase link --project-ref ihpvvlcqsuileijgrfrd
   npx supabase migration list
   ```
   - Chỉ tiếp tục nếu `20261130000000_ai_assistant_limits.sql` chưa nằm trong danh sách đã apply trên Remote.
2. **Áp dụng migration (chỉ thêm bảng/RPC mới, không phá hủy dữ liệu cũ):**
   ```bash
   npx supabase db push
   ```
3. **Kiểm tra secrets trên Supabase (không in key ra terminal/log) & deploy Edge Function:**
   ```bash
   npx supabase secrets list
   npx supabase functions deploy analyze-timetable-image --no-verify-jwt
   ```
   - Đảm bảo `GEMINI_API_KEY` đã được thiết lập trong Supabase Secrets.

### C. Kịch bản Live Smoke Test (sau khi deploy)
1. Gửi câu hỏi hợp lệ về học tập (`feature: "ai_assistant"`, `message` ngắn) -> HTTP 200, nhận `reply`, `remainingDaily` giảm từ `20` xuống `19`.
2. Gửi yêu cầu tạo lịch học -> kiểm tra đề xuất chỉ là bản nháp, chưa ghi DB.
3. Gửi câu hỏi ngoài phạm vi -> bị từ chối lịch sự (ở app layer tốn 0 lượt; ở Edge Function trả `outOfScope: true`).
4. Gửi tin nhắn `> 800` ký tự hoặc payload `> 4000` input tokens -> HTTP 400 (`MESSAGE_TOO_LONG` / `INPUT_TOO_LARGE`), không tiêu tốn quota.
5. Gửi `action: "get_quota", feature: "ai_assistant"` -> kiểm tra `remaining_daily` và `total_daily_limit: 20` (không ảnh hưởng quota `2/ngày` của OCR).
6. Gửi 2 request đồng thời cùng `installationId` -> request thứ 2 nhận HTTP 409 (`REQUEST_IN_PROGRESS`).
7. Kiểm tra timeout (25s) và lỗi Gemini -> trả `TIMEOUT` / `GEMINI_HTTP_*`, không retry vô hạn.
8. Gửi quá `5` request trong 1 phút -> nhận HTTP 429 (`RATE_LIMITED`).

### D. Bảng phân loại mức độ xác minh hiện tại
| Hạng mục | Trạng thái xác minh | Chi tiết |
| :--- | :--- | :--- |
| **Đã kiểm tra bằng unit test** | **Đạt** | `flexible_scheduling_and_ai_assistant_test.dart` (21/21), `g9_0_1` (8/8), `g9_0_2` (11/11), `g9_0_3` (7/7), `g9_0_4` (5/5), `backup_restore_test.dart` (21/21), `overview_and_streak` + `statistics` + `widget_test` (58/58). |
| **Đã kiểm tra bằng MockClient** | **Đạt** | Xác minh `ExamPilotAiAssistantService` xử lý HTTP 429 và lỗi mất mạng với 0 auto-retry. |
| **Đã kiểm tra bằng Supabase thực tế** | **Chưa kiểm tra** | `supabase` CLI chưa cài trên máy và chưa được phép deploy/apply migration lên Cloud. |
| **Đã gọi Gemini thành công** | **Chưa kiểm tra** | Chưa thực hiện live request tới Gemini qua Supabase Edge Function. |
| **Chưa kiểm tra** | **Cần thực hiện sau khi deploy** | Live Smoke Test 8 bước trên Supabase Cloud (`db push` + `functions deploy`) và kiểm chứng trực tiếp OCR + AI Assistant cùng hoạt động trên môi trường thật. |


