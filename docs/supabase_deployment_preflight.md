# ExamPilot – Supabase Pre-Deployment Audit (`ExampilotAI`)

## 1. Trạng thái thực tế (Read-Only Audit)

- **Project:** `ExampilotAI` (`ihpvvlcqsuileijgrfrd`), region `ap-southeast-1` (Singapore), Postgres `17.11.0.019`, trạng thái **`ACTIVE_HEALTHY`**.
- **Supabase CLI:** `3.4.0` (chạy qua `npx supabase`).
- **Migration list (`npx supabase migration list --remote`):**
  - Local: `20261116000000_gemini_usage_limits.sql`, `20261130000000_ai_assistant_limits.sql`.
  - Remote: cả hai đều trống (`remote: ""`).
- **Kiểm tra schema `public` thực tế:**
  - `npx supabase inspect db table-stats --linked` trả về **`rows: []`** (schema `public` hiện **chưa có bất kỳ bảng nào**, không có bảng tương đương dưới tên khác).
  - Không tồn tại `supabase_migrations.schema_migrations` (chỉ có `auth.schema_migrations` và `realtime.schema_migrations`).
  - **Lý do `supabase_migrations.schema_migrations` chưa tồn tại:** Dự án mới chưa từng chạy `supabase db push` lần nào; Supabase CLI chỉ tự khởi tạo schema/bảng `supabase_migrations.schema_migrations` trong lần `db push` đầu tiên.
- **Dry-run (`npx supabase db push --dry-run --linked`):**
  - Xác nhận CLI `3.4.0` sẽ tự khởi tạo lịch sử migration và lần lượt áp dụng 2 file:
    1. `20261116000000_gemini_usage_limits.sql`
    2. `20261130000000_ai_assistant_limits.sql`
- **Edge Function & Secrets:**
  - `analyze-timetable-image` remote đang `ACTIVE` ở **`version: 7`** (`verify_jwt: false`) — bản cũ trước khi bổ sung AI Assistant.
  - Secret **`GEMINI_API_KEY`** đã tồn tại trên Supabase Secrets.

## 2. Phân tích từng Migration

### A. Migration 1: `supabase/migrations/20261116000000_gemini_usage_limits.sql` (OCR Gemini)
- **Các đối tượng tạo mới:**
  - **Bảng:**
    1. `public.gemini_usage_config` (`id` PK=1, `max_requests_per_day_device = 2`, `max_requests_per_minute_device = 2`, `max_in_flight_device = 1`, `max_requests_per_day_global = 100`, `max_output_tokens = 2048`, `in_flight_timeout_seconds = 120`, `updated_at`) + seed 1 dòng mặc định (`ON CONFLICT (id) DO NOTHING`).
    2. `public.gemini_usage_logs` (`id` UUID PK, `installation_id`, `client_ip`, `feature`, `request_id` UNIQUE, `model`, `prompt_tokens`, `output_tokens`, `total_tokens`, `status`, `error_code`, `created_at`, `latency_ms`).
  - **Index (4 index):** `idx_gemini_usage_device_created`, `idx_gemini_usage_global_created`, `idx_gemini_usage_in_flight` (partial `WHERE status = 'processing'`), `idx_gemini_usage_ip_created` (partial `WHERE client_ip IS NOT NULL`).
  - **RPC (`SECURITY DEFINER`):**
    1. `public.check_and_acquire_gemini_quota(p_installation_id, p_client_ip, p_request_id, p_feature, p_model)`
    2. `public.release_gemini_quota(p_request_id, p_status, p_prompt_tokens, p_output_tokens, p_total_tokens, p_latency_ms, p_error_code)`
    3. `public.get_device_gemini_quota(p_installation_id)`
  - **Trigger:** Không có.
  - **RLS & Quyền:** Bật RLS trên cả 2 bảng, `REVOKE ALL` từ `anon, authenticated`, `GRANT ALL` cho `service_role`. `GRANT EXECUTE` cho `service_role` trên `check_and_acquire_gemini_quota` & `release_gemini_quota`; `GRANT EXECUTE` cho `service_role, anon, authenticated` trên `get_device_gemini_quota`.
- **Vai trò đối với OCR hiện tại:**
  - Đây chính là migration nền tảng Phase 7B.0 của OCR Gemini.
  - **Vì hiện chưa được áp dụng lên Remote**, `index.ts` (v7) khi gọi `supabase.rpc("check_and_acquire_gemini_quota", ...)` bị lỗi `quotaRpcError` và đang rơi về **in-memory fallback rate limiter** (`checkFallbackRateLimit`: tối đa `2 req/phút` theo IP trên từng isolate, không lưu log token, không giới hạn ngày bền vững); `get_quota` trả fallback cứng `2/2`.
- **Ảnh hưởng khi áp dụng:**
  - Không làm mất dữ liệu (schema `public` đang trống).
  - Không làm hỏng OCR: ngược lại, OCR sẽ chuyển từ in-memory fallback sang cơ chế quota DB chuẩn (`2 req/ngày/device`, `2 req/phút/device`, `1 in-flight`, `100 req/ngày/global`). **Lưu ý:** Sau khi áp dụng, giới hạn `2 req/ngày/device` cho OCR sẽ được thực thi nghiêm ngặt hơn so với fallback hiện tại.

### B. Migration 2: `supabase/migrations/20261130000000_ai_assistant_limits.sql` (AI Assistant)
- **Các đối tượng tạo mới:**
  - **Bảng:**
    1. `public.ai_assistant_usage_config` (`id` PK=1, `max_input_tokens = 4000`, `max_output_tokens = 800`, `5 req/phút/device`, `20 req/ngày/device`, `1 in-flight/device`, `100 req/ngày/global`, `in_flight_timeout_seconds = 60`, `updated_at`) + seed 1 dòng mặc định (`ON CONFLICT (id) DO NOTHING`).
    2. `public.ai_assistant_usage_logs` (`id` UUID PK, `request_id` UNIQUE, `installation_id`, `client_ip`, `model`, `status`, `error_code`, `prompt_tokens`, `output_tokens`, `total_tokens`, `latency_ms`, `created_at`, `completed_at`).
  - **Index (2 index):** `idx_ai_assistant_logs_install_created`, `idx_ai_assistant_logs_created_status`.
  - **RPC (`SECURITY DEFINER`):**
    1. `public.check_and_acquire_ai_assistant_quota(p_installation_id, p_client_ip, p_request_id, p_model)`
    2. `public.release_ai_assistant_quota(p_request_id, p_status, p_prompt_tokens, p_output_tokens, p_total_tokens, p_latency_ms, p_error_code)`
    3. `public.get_device_ai_assistant_quota(p_installation_id)`
  - **RLS, `GRANT` / `REVOKE` & `service_role`:**
    - Bật RLS + policy chặn toàn bộ truy cập trực tiếp (`USING (false) WITH CHECK (false)`) trên cả 2 bảng.
    - `GRANT ALL ... TO service_role` trên cả 2 bảng.
    - `REVOKE ALL ... FROM PUBLIC, anon, authenticated` và `GRANT EXECUTE ... TO service_role` cho `check_and_acquire_ai_assistant_quota` & `release_ai_assistant_quota`.
    - `GRANT EXECUTE ... TO service_role, anon, authenticated` cho `get_device_ai_assistant_quota`.
- **Cô lập với OCR:** Dùng bảng và RPC hoàn toàn tách biệt, không đọc/ghi/sửa `gemini_usage_config`, `gemini_usage_logs` hay quota `2/ngày` của OCR.
- **Idempotency & Rollback:**
  - Dùng `IF NOT EXISTS`, `ON CONFLICT (id) DO NOTHING`, `DROP POLICY IF EXISTS`, `CREATE OR REPLACE FUNCTION` nên chạy lại an toàn.
  - Có thể rollback riêng AI Assistant bằng `DROP FUNCTION IF EXISTS` cho 3 RPC và `DROP TABLE IF EXISTS` cho 2 bảng `ai_assistant_usage_*` mà không ảnh hưởng OCR.

## 3. Những rủi ro nếu triển khai

1. **Thay đổi hành vi thực thi quota OCR (mức thấp, đúng thiết kế):** Khi `20261116000000` được apply, OCR sẽ bắt đầu bị chặn sau `2 req/ngày/device` thay vì fallback vô hạn theo ngày như hiện tại khi thiếu bảng.
2. **Thứ tự triển khai sai (mức trung bình nếu làm ngược):** Nếu deploy Edge Function trước khi chạy `db push`, request `ai_assistant` sẽ lỗi RPC và rơi về fallback `2 req/phút`.
3. **Chạy thủ công SQL Editor mà không ghi history:** Nếu copy SQL chạy tay trên Dashboard mà không dùng `npx supabase db push`, cần chạy `npx supabase migration repair --status applied <version>` để tránh CLI chạy lại ở lần `db push` sau. **Giải pháp tốt nhất:** dùng trực tiếp `npx supabase db push` ngay từ đầu để CLI tự khởi tạo `supabase_migrations.schema_migrations` và đồng bộ cả 2 migration.

## 4. Thứ tự triển khai an toàn

1. **Áp dụng cả 2 migration bằng `npx supabase db push`** (tự động tạo `supabase_migrations.schema_migrations` và chạy `20261116000000` trước, `20261130000000` sau — không cần baseline hay repair vì Remote `public` đang trống 100%).
   - *Có cần áp dụng migration OCR cũ trước không?* **Có**, nên áp dụng trước (CLI tự làm theo thứ tự timestamp) để OCR có quota DB thực sự và history khớp hoàn toàn với repo.
   - *Có thể áp dụng riêng migration AI Assistant không?* Không nên tách bằng `db push` vì CLI đẩy toàn bộ migration pending theo thứ tự; chỉ áp dụng riêng nếu cố tình chạy SQL thủ công, nhưng việc đó không cần thiết và làm lệch lịch sử migration.
2. **Xác nhận lại migration trên Remote** bằng `npx supabase migration list --remote`.
3. **Deploy Edge Function `analyze-timetable-image`** với `--no-verify-jwt`.
4. **Kiểm tra danh sách functions** (`npx supabase functions list`) và thực hiện Live Smoke Test (OCR + AI Assistant).

## 5. Các lệnh cụ thể sẽ chạy ở giai đoạn tiếp theo (khi bạn cho phép)

```bash
npx supabase db push
npx supabase migration list --remote
npx supabase functions deploy analyze-timetable-image --no-verify-jwt
npx supabase functions list
```

## 6. Kết luận

**SAFE TO DEPLOY** (An toàn để triển khai theo đúng thứ tự ở Mục 4 và 5).

**Lý do:**
- Project `ExampilotAI (ihpvvlcqsuileijgrfrd)` đang `ACTIVE_HEALTHY`, CLI `3.4.0` kết nối ổn định và dry-run `db push` xác nhận chạy sạch 2 migration theo đúng thứ tự.
- Schema `public` trên Remote hiện trống hoàn toàn (`rows: []`), không có xung đột bảng/RPC hay rủi ro mất dữ liệu cũ.
- `20261130000000_ai_assistant_limits.sql` cô lập hoàn toàn bảng, log và RPC với OCR, có RLS và phân quyền `service_role` đầy đủ.
- Secret `GEMINI_API_KEY` đã sẵn sàng trên Supabase Secrets.
