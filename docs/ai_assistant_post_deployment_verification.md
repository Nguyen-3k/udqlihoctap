# Post-Deployment Verification – ExamPilot AI Assistant

**Project:** `ExampilotAI` (`ihpvvlcqsuileijgrfrd`, Production)  
**Edge Function:** `analyze-timetable-image` (Version `9`, `ACTIVE`, `verify_jwt: false`)  
**Migrations:** `20261116000000_gemini_usage_limits.sql`, `20261130000000_ai_assistant_limits.sql`

---

## 1. Database Verification
- **Đã xác minh thực tế (`npx supabase migration list --remote`):** Cả 2 migration `20261116000000` và `20261130000000` đều đã được áp dụng đồng bộ trên Remote.
- **Đã xác minh thực tế (`npx supabase inspect db table-stats --linked`):**
  - `public.gemini_usage_config`: tồn tại, `estimated_row_count: 1`, `index_size: 16 kB`.
  - `public.gemini_usage_logs`: tồn tại, `estimated_row_count: 0`, `index_size: 48 kB`.
  - `public.ai_assistant_usage_config`: tồn tại, `estimated_row_count: 1`, `index_size: 16 kB`.
  - `public.ai_assistant_usage_logs`: tồn tại, `estimated_row_count: 0`, `index_size: 32 kB`.
- **Chỉ xác minh bằng source code:** Các giá trị cấu hình mặc định trong 2 bảng config (`2/ngày/device` cho OCR; `4000` input tokens, `800` output tokens, `5/phút`, `20/ngày`, `1` in-flight, `100/ngày` global cho AI Assistant) và danh sách index khớp với định nghĩa SQL của 2 migration; chưa có dữ liệu OCR cũ nào bị ghi đè (`0` logs trước kiểm tra).

## 2. RPC and Permissions Verification
- **Đã xác minh thực tế (qua live smoke test `get_quota`):**
  - RPC `get_device_ai_assistant_quota` hoạt động thực tế trên Postgres (trả `"feature": "ai_assistant"`, `"remaining_daily": 20`, `"total_daily_limit": 20`, `"reset_at": "2026-12-01T00:00:00+00:00"`).
  - RPC `get_device_gemini_quota` hoạt động thực tế trên Postgres (trả `"remaining_daily": 2`, `"total_daily_limit": 2`, `"reset_at": "2026-12-01T00:00:00+00:00"`).
- **Chỉ xác minh bằng source code:**
  - RLS được bật trên cả 4 bảng; `ai_assistant_usage_*` có policy chặn truy cập trực tiếp (`USING (false) WITH CHECK (false)`).
  - `REVOKE ALL` từ `PUBLIC, anon, authenticated` và `GRANT EXECUTE ... TO service_role` trên `check_and_acquire_ai_assistant_quota` & `release_ai_assistant_quota`.
  - `GRANT ALL` trên các bảng config/logs cho `service_role`.
- **Chưa thể kiểm tra trực tiếp:** Truy vấn `pg_policies` / `information_schema.role_routine_grants` trực tiếp trên Postgres vì `supabase inspect db` chỉ cung cấp thống kê bảng/index đọc sẵn.

## 3. Edge Function Verification
- **Đã xác minh thực tế (`npx supabase functions list`):** `analyze-timetable-image` đang `ACTIVE`, `version: 9`, `verify_jwt: false`.
- **Chỉ xác minh bằng source code ([index.ts](file:///c:/Flutter PJ/exampilot/supabase/functions/analyze-timetable-image/index.ts), [ai_assistant_config.ts](file:///c:/Flutter PJ/exampilot/supabase/functions/analyze-timetable-image/ai_assistant_config.ts)):**
  - `action === "get_quota"` phân nhánh theo `feature === "ai_assistant"` sang `get_device_ai_assistant_quota`.
  - Validate `message` (`<= 800` ký tự) và `<= 4000` input tokens **trước** khi gọi RPC acquire quota.
  - Luồng `ai_assistant` gọi `check_and_acquire_ai_assistant_quota` và giải phóng trong `finally` qua `release_ai_assistant_quota`; luồng OCR giữ nguyên `check_and_acquire_gemini_quota` và `release_gemini_quota`.
  - `maxRetriesPerModel = 0` cho `ai_assistant` (không retry ngoài ý muốn); lỗi HTTP có sanitize `key=[REDACTED]`, không log API key.

## 4. Secret Presence Verification
- **Đã xác minh thực tế (`npx supabase secrets list`):** Secret **`GEMINI_API_KEY`** **có tồn tại** trên project `ExampilotAI` (cùng các secrets hệ thống `SUPABASE_*`). Không đọc, in hoặc lưu giá trị secret.

## 5. OCR Quota Isolation
- **Đã xác minh thực tế:** `get_quota` cho `timetable_analysis` trả `2/2`, độc lập hoàn toàn với `20/20` của `ai_assistant`.
- **Chỉ xác minh bằng source code:** AI Assistant ghi log vào `ai_assistant_usage_logs` và đọc từ `ai_assistant_usage_config`, không chạm vào `gemini_usage_config` hay `gemini_usage_logs`.

## 6. AI Assistant Quota Verification
- **Đã xác minh thực tế:** `get_quota` cho `ai_assistant` trả `remaining_daily: 20`, `total_daily_limit: 20` từ Postgres RPC.
- **Chưa thể kiểm tra thực tế trên Production:** Giới hạn `5 req/phút`, `20 req/ngày`, `1 in-flight`, `100 req/ngày` global (không spam request trên Production theo đúng quy tắc kiểm tra an toàn; các kịch bản này đã được kiểm tra ở unit test/SQL).

## 7. Smoke Test Results (Production Endpoint, Device ID: `post_deploy_smoke_001`)
Tất cả 5 smoke test an toàn (0 lượt tiêu thụ quota, 0 lượt gọi Gemini) đều **ĐẠT**:
1. `POST {action: "get_quota", feature: "ai_assistant"}` → **HTTP 200**: `{"feature":"ai_assistant","success":true,"reset_at":"2026-12-01T00:00:00+00:00","remaining_daily":20,"total_daily_limit":20}`.
2. `POST {action: "get_quota", feature: "timetable_analysis"}` → **HTTP 200**: `{"success":true,"reset_at":"2026-12-01T00:00:00+00:00","remaining_daily":2,"total_daily_limit":2}`.
3. `POST {feature: "ai_assistant", message: ""}` → **HTTP 400**: `{"success":false,"errorCode":"INVALID_MESSAGE","error":"Vui lòng nhập nội dung câu hỏi hợp lệ."}`.
4. `POST {feature: "ai_assistant", message: "<805 chars>"}` → **HTTP 400**: `{"success":false,"errorCode":"MESSAGE_TOO_LONG","error":"Tin nhắn vượt quá giới hạn 800 ký tự."}`.
5. `POST {feature: "timetable_analysis"}` (thiếu ảnh) → **HTTP 400**: `{"success":false,"errorCode":"INVALID_IMAGE","error":"Vui lòng cung cấp dữ liệu hình ảnh dạng Base64 hợp lệ."}`.

## 8. Các mục chưa thể xác minh
- **Gọi Gemini AI chat thật qua Edge Function trên Production:** Chưa thực hiện (tuân thủ quy tắc không gọi Gemini chat thật / không tiêu thụ quota thực khi chưa được cho phép).
- **Gửi ảnh OCR thật trên Production:** Chưa thực hiện.
- **Kiểm tra trực tiếp rate limit `429` / `409 in-flight` trên Production:** Chưa thực hiện (tránh tạo request liên tục lên Production).
- **Truy vấn trực tiếp `pg_policies` / ACL trong Postgres:** Chưa thực hiện qua CLI read-only.

## 9. Kết luận

**PASS WITH WARNINGS**

- **Lý do đạt:** Migration DB, 4 bảng, các RPC đọc quota, Secret `GEMINI_API_KEY`, Edge Function v9, sự cô lập giữa quota OCR (`2/ngày`) và AI Assistant (`20/ngày`), cùng 5 smoke test validation/read-only đều đã được xác minh thành công trên Production.
- **Cảnh báo (Warnings):** Chưa có bằng chứng gọi **Gemini API thật** thành công end-to-end từ Production Edge Function (vì không được phép tiêu thụ quota Gemini trong đợt kiểm tra này), nên chưa kết luận Gemini chat hoạt động thực tế cho tới khi chạy 1 request chat thật được phép.
