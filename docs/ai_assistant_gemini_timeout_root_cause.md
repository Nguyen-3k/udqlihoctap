# ExamPilot – Gemini Timeout Root Cause Analysis (`ai_assistant`)

**Ngày phân tích:** 2026-11-30  
**Phạm vi:** READ-ONLY (không gọi Gemini API, không sửa code/secrets/DB).  
**Đối tượng:** Edge Function `analyze-timetable-image` v9 (`ExampilotAI`) và `ExamPilotAiAssistantService`.

---

## 1. Model ID thực tế & Cấu hình Payload

- **Đọc `GEMINI_MODEL` (`index.ts` dòng 158):**
  ```ts
  const configuredModel = (Deno.env.get("GEMINI_MODEL") || "gemini-3.8-flash").trim();
  ```
  - Vì `GEMINI_MODEL` **không có** trong danh sách Supabase Secrets (`npx supabase secrets list` chỉ có `GEMINI_API_KEY` và `SUPABASE_*`), giá trị mặc định được dùng là **`gemini-3.8-flash`**.
- **Fallback model (`index.ts` dòng 401–404):**
  ```ts
  const candidateModels = [
    configuredModel,
    ...(configuredModel !== "gemini-3-flash-preview" ? ["gemini-3-flash-preview"] : []),
  ];
  ```
  - Danh sách thử tuần tự gồm: `["gemini-3.8-flash", "gemini-3-flash-preview"]`.
- **Đối chiếu tài liệu Google Gemini API:**
  - Cả `gemini-3.8-flash` và `gemini-3-flash-preview` đều là các định danh model thuộc họ Gemini 3 Flash hỗ trợ **thinking** (mức `low`/`medium`/`high`).
- **Endpoint, Method & Payload (`index.ts` dòng 447–499):**
  - **Endpoint:** `https://generativelanguage.googleapis.com/v1beta/models/${activeModel}:generateContent?key=...` (non-streaming).
  - **Method & Header:** `POST`, `Content-Type: application/json`.
  - **Payload AI Assistant (`isAiAssistant === true`):**
    - `contents`: `[{ role: "user", parts: [{ text: activeVisionPrompt }] }]` — **không** gửi `inline_data` ảnh OCR (`hasImage === false`).
    - `generationConfig`: `response_mime_type: "application/json"`, `response_schema: AI_ASSISTANT_JSON_SCHEMA`, `temperature: 0.2`, `maxOutputTokens: 800`.
    - **`thinkingConfig`:** **Không được cấu hình** trong `generationConfig`.

---

## 2. Request Flow (Flutter ↔ Edge Function ↔ Gemini)

1. **Flutter (`ExamPilotAiAssistantService._callRemoteAssistant`, `lib/services/ai/exam_pilot_ai_assistant_service.dart`):**
   - Gửi `POST` tới `SupabaseConfig.analyzeTimetableFunctionUrl` với `.timeout(Duration(seconds: 25))` (`AiAssistantConfig.requestTimeout`).
2. **Edge Function (`index.ts`):**
   - Validate `message` (`<= 800` chars) & ước lượng input tokens (`<= 4000`).
   - Gọi `check_and_acquire_ai_assistant_quota`.
   - Lặp qua `candidateModels` (`i = 0..1`). Với `isAiAssistant`, `maxRetriesPerModel = 0`.
   - Trong `catch (err)`: nếu `err?.name === "AbortError"`, trả `HTTP 500` với `errorCode: "TIMEOUT"`.
   - Trong `finally`: gọi `release_ai_assistant_quota` để giải phóng `in-flight lock`.

---

## 3. Timeout Implementation & UX Bug

- **Timeout trên Edge Function (`index.ts` dòng 491–492):**
  - `AbortController` đặt timeout **`25000ms` (25 giây)** cho **từng lần `fetch` tới Gemini** (không phải tổng thời gian toàn bộ Edge Function).
  - Nếu `candidateModels[0]` bị `AbortError` (`25s`), dòng 509 (`if (i < candidateModels.length - 1) break;`) sẽ **chuyển sang `candidateModels[1]`** với thêm một bộ đếm `25s` nữa (tổng thời gian chờ tối đa có thể lên tới **50 giây**).
  - Nếu `candidateModels[0]` trả `503` (dòng 580+), Edge Function cũng chuyển sang `candidateModels[1]` (`25s`).
- **Xung đột timeout phía Flutter Client:**
  - Flutter client đặt timeout **25 giây** cho toàn bộ HTTP request tới Edge Function. Do đó, chỉ cần Edge Function mất >25s (cold start + RPC + Gemini, hoặc fallback sang model thứ 2), **Flutter client sẽ ngắt kết nối ở giây thứ 25** trong khi Edge Function vẫn tiếp tục chạy nền cho tới khi hết hạn.
- **UX Bug thông báo lỗi (`index.ts` dòng 690–692):**
  ```ts
  const errorMessage = isTimeout
    ? "Quá trình phân tích ảnh bằng Gemini AI bị quá hạn (Timeout 25s). Vui lòng thử lại với ảnh dung lượng nhỏ hơn."
    : ...
  ```
  - Thông báo timeout được viết cứng cho OCR ảnh từ Phase 7B.0 và chưa tách theo `isAiAssistant`.
- **Phân biệt lỗi HTTP (`index.ts` dòng 521–562 & 687–703):**
  - `429` → `HTTP 429` (`GOOGLE_RATE_LIMIT_EXCEEDED`).
  - `503` → `HTTP 503` (`GEMINI_UNAVAILABLE`).
  - Các lỗi HTTP khác từ Gemini (như `404`, `400`) → `HTTP 502` (`GEMINI_HTTP_<status>`).
  - `AbortError` → `HTTP 500` (`TIMEOUT`, hiện chưa trả `504` và thông báo dùng nhầm văn bản OCR).

---

## 4. Production Logs (Khả năng truy xuất)

- `npx supabase functions --help` xác nhận Supabase CLI `3.4.0` **không có lệnh `functions logs`** (chỉ có `list`, `delete`, `download`, `deploy`, `new`, `serve`).
- `npx supabase inspect db` chỉ cung cấp thống kê bảng/index đọc sẵn, không cho truy vấn trực tiếp các dòng trong `ai_assistant_usage_logs` (`latency_ms`, `model`, `error_code`).
- **Kết quả quan sát gián tiếp từ lần chạy Test 1 (`task-16834`):**
  - Tổng thời gian từ lúc gửi request đến khi nhận `HTTP 500 (TIMEOUT)` là **~35 giây** (`15:30:10` → `15:30:45`).
  - `ai_assistant_usage_logs` đã được ghi nhận và giải phóng lock (`remaining_daily` giảm `20 → 19`).
- **Phần chưa thể xác minh từ CLI:**
  - Log chi tiết từng dòng `[Gemini Call Start]` / `[Gemini Fetch Error]`, `activeModel` cuối cùng gây timeout, và `upstream HTTP status` của `candidateModels[0]` (cần xem trực tiếp trong **Supabase Dashboard → Edge Functions → `analyze-timetable-image` → Logs** và **Table Editor → `ai_assistant_usage_logs`**).

---

## 5. Root Cause có bằng chứng & Giả thuyết chưa xác minh

### A. Bằng chứng xác thực từ code & hành vi quan sát được
1. **Không có `thinkingConfig` trong `generationConfig`:** Với các model Gemini 3 Flash (`gemini-3.8-flash` / `gemini-3-flash-preview`), khi không đặt `thinkingConfig` (ví dụ `thinkingLevel: "minimal"` hoặc `"low"`), model bật thinking mặc định kết hợp `response_schema` JSON nên thời gian xử lý dễ vượt ngưỡng `25s`.
2. **Chuỗi fallback model nối tiếp với timeout 25s/lần và tổng thời gian ~35s:** Request Test 1 mất ~35s mới trả `HTTP 500 TIMEOUT` — khớp với kịch bản model 1 trả lỗi transient/chậm (~5–10s) rồi model 2 (`gemini-3-flash-preview`) chạm ngưỡng `AbortController` `25s` (hoặc cold start + RPC + `25s` trên 1 model).
3. **Timeout phía Flutter (25s) ≤ Timeout per-model của Edge Function (25s):** Gây rủi ro client timeout sớm trước khi Edge Function kịp trả kết quả hoặc thông báo lỗi.
4. **Thông báo lỗi `AbortError` hardcoded cho OCR** khiến AI Assistant nhận thông báo sai ngữ cảnh.

### B. Giả thuyết chưa xác minh (cần Dashboard Logs để chốt 100%)
- Chưa xác minh được từ logs Production xem `gemini-3.8-flash` ở `Attempt 1/2` trả về `503`, `404`, hay cũng bị `AbortError` trước khi sang `gemini-3-flash-preview`.
- Chưa xác minh được độ trễ mạng từ Supabase Edge Runtime (`ap-southeast-1`) tới `generativelanguage.googleapis.com` tại thời điểm `15:30+07:00`.

---

## 6. Phương án khắc phục theo thứ tự ưu tiên (Đề xuất, chưa sửa)

1. **Ưu tiên 1 – Cấu hình `thinkingConfig` / kiểm tra `GEMINI_MODEL` cho tác vụ chat nhanh:**
   - Với `isAiAssistant`, bổ sung `thinkingConfig` ở mức thấp (`minimal` / `low` hoặc `thinkingBudget` phù hợp theo model) để giảm độ trễ từ >25s xuống vài giây.
   - Kiểm tra Dashboard Logs xem `gemini-3.8-flash` có gặp lỗi/chậm trên project hay không trước khi cân nhắc đặt `GEMINI_MODEL` (ví dụ `gemini-2.5-flash` hoặc `gemini-3-flash-preview`).
2. **Ưu tiên 2 – Sửa thông báo timeout theo feature (`index.ts` dòng 690):**
   - Tách riêng thông báo cho `isAiAssistant`: *"Trợ lý AI phản hồi quá thời gian chờ (Timeout). Vui lòng thử lại với câu hỏi ngắn gọn hơn."* (và cân nhắc trả HTTP `504` cho timeout).
3. **Ưu tiên 3 – Đồng bộ ngân sách timeout Edge Function vs Flutter Client:**
   - Edge Function nên dùng một **tổng deadline** cho toàn bộ vòng lặp Gemini (ví dụ `22s` tổng, thay vì `25s` × 2 models = `50s`), trong khi Flutter client đặt timeout lớn hơn (ví dụ `30s`) để luôn nhận được lỗi có cấu trúc từ Edge Function thay vì tự ngắt ở `25s`.
4. **Ưu tiên 4 – Fallback/Retry có kiểm soát:**
   - Chỉ chuyển sang `candidateModels[1]` khi `candidateModels[0]` lỗi nhanh (`404`/`503`) và **thời gian còn lại > 8s**; tuyệt đối không chạy thêm `25s` mới nếu `candidateModels[0]` đã timeout, đảm bảo không giữ in-flight lock quá lâu và không tiêu thụ quota trùng.

---

## 7. Kết luận

**`PARTIALLY CONFIRMED`**

- **Đã xác nhận chắc chắn qua source code & thực nghiệm:** Flow payload AI Assistant đúng chuẩn (không gửi nhầm ảnh OCR), `GEMINI_MODEL` không đặt trong Secrets nên dùng mặc định `gemini-3.8-flash` (fallback `gemini-3-flash-preview`) **không kèm `thinkingConfig`**, `AbortController` `25s` nằm ở vòng lặp từng model, Flutter client cũng đặt `25s`, và thông báo `TIMEOUT` bị hardcoded cho OCR.
- **Chưa xác nhận hoàn toàn (cần xem Supabase Dashboard Logs):** Trạng thái HTTP cụ thể của `Attempt 1/2` (`gemini-3.8-flash`) và thời gian xử lý từng bước (`latency_ms`) trong `ai_assistant_usage_logs` tại thời điểm `15:30+07:00`.
