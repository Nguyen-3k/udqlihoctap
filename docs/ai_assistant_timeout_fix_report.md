# ExamPilot – G9 AI Assistant Timeout Fix Report

**Ngày thực hiện:** 2026-11-30  
**Trạng thái:** Đã sửa code ở local và kiểm thử đơn vị/regression (chưa deploy lên Production, chưa gọi Gemini thật theo đúng yêu cầu).

---

## 1. Nguyên nhân đã xử lý
1. **Thiếu `thinkingConfig` cho AI Assistant:** Với model Gemini 3 Flash (`gemini-3.8-flash` / `gemini-3-flash-preview`), khi không cấu hình `thinkingConfig`, model suy luận sâu mặc định kết hợp JSON `response_schema`, dễ vượt ngưỡng 25 giây.
2. **Timeout không dùng ngân sách tổng (Total Budget):** Edge Function trước đây đặt `25s` cho từng model trong `candidateModels` (tổng tối đa có thể lên tới 50s) và cho phép fallback ngay cả sau `AbortError`, trong khi Flutter client cũng timeout ở `25s`.
3. **Thông báo timeout & mã lỗi dùng chung với OCR:** Lỗi `AbortError` của AI Assistant trả thông báo *"Quá trình phân tích ảnh bằng Gemini AI bị quá hạn..."* và chưa tách các mã lỗi `TIMEOUT`, `UPSTREAM_UNAVAILABLE`, `RATE_LIMITED`, `INVALID_MODEL`, `INVALID_RESPONSE`, `INTERNAL_ERROR`.

---

## 2. Các file thay đổi
- `supabase/functions/analyze-timetable-image/ai_assistant_config.ts`
- `supabase/functions/analyze-timetable-image/index.ts` (chỉ trong nhánh `isAiAssistant`)
- `lib/services/ai/ai_assistant_config.dart`
- `lib/services/ai/exam_pilot_ai_assistant_service.dart`
- `test/flexible_scheduling_and_ai_assistant_test.dart`

Không sửa migrations, database, quota, secrets hoặc luồng OCR.

---

## 3. Timeout Architecture mới
- **Server (`AI_ASSISTANT_LIMITS`):**
  - `totalTimeoutMs = 20000` (tổng ngân sách **20 giây** cho toàn bộ vòng lặp gọi Gemini của một request `ai_assistant`).
  - `minFallbackBudgetMs = 6000` (không bắt đầu fallback sang model thứ 2 nếu thời gian còn lại `< 6 giây`).
  - Trước mỗi lần `fetch`, tính `remainingBudgetMs = aiDeadlineAt - Date.now()`; nếu `<= 0` thì ném `AbortError` ngay lập tức.
- **Flutter Client (`AiAssistantConfig.requestTimeout`):**
  - Tăng từ `25s` lên **`30s`** (`Duration(seconds: 30)`), đủ dài hơn ngân sách `20s` + cold start/RPC của Edge Function để nhận lỗi có cấu trúc từ server thay vì tự timeout sớm, nhưng vẫn đủ ngắn cho trải nghiệm chat.
  - Phân biệt rõ client `TimeoutException` (`"Kết nối tới máy chủ AI quá thời gian chờ (30s)..."`) và server `TIMEOUT` (`HTTP 504`).

---

## 4. Thinking Configuration
- Bổ sung `AI_ASSISTANT_THINKING_CONFIG = { thinkingLevel: "low" }` vào `generationConfig.thinkingConfig` **chỉ khi `isAiAssistant === true`**, dựa theo tài liệu chính thức của Gemini 3 (`thinkingConfig.thinkingLevel`).
- Giữ nguyên `response_mime_type: "application/json"`, `response_schema: AI_ASSISTANT_JSON_SCHEMA`, `temperature: 0.2`, `maxOutputTokens: 800` và toàn bộ prompt tiếng Việt.
- Không tự ý đổi model ID; giữ nguyên `GEMINI_MODEL` / fallback hiện có.

---

## 5. Error Mapping (Tách riêng AI Assistant vs OCR)
| Tình huống | AI Assistant (`errorCode` / HTTP) | OCR (`!isAiAssistant`) |
| :--- | :--- | :--- |
| Upstream timeout (`AbortError`) | `TIMEOUT` / `HTTP 504` (*"Trợ lý AI phản hồi quá thời gian chờ..."*) | Giữ nguyên `TIMEOUT` / `HTTP 500` (*"Quá trình phân tích ảnh..."*) |
| Quá tải / lỗi 503 hoặc lỗi 5xx khác | `UPSTREAM_UNAVAILABLE` / `HTTP 503` hoặc `502` | Giữ nguyên `GEMINI_UNAVAILABLE` / `GEMINI_HTTP_*` |
| Vượt tần suất Google `429` | `RATE_LIMITED` / `HTTP 429` | Giữ nguyên `GOOGLE_RATE_LIMIT_EXCEEDED` |
| Model không hợp lệ (`404` / `400 model`) | `INVALID_MODEL` / `HTTP 502` | Giữ nguyên `GEMINI_HTTP_*` |
| `MAX_TOKENS`, rỗng, JSON sai | `INVALID_RESPONSE` / `HTTP 200` | Giữ nguyên `TOKEN_LIMIT_EXCEEDED`, `EMPTY_AI_RESPONSE`, `JSON_PARSE_ERROR` |
| Lỗi ngoại lệ không mong muốn | `INTERNAL_ERROR` / `HTTP 500` | Giữ nguyên `INTERNAL_ERROR` / `HTTP 500` |

Không trả raw exception hay secret cho client.

---

## 6. Fallback Behavior
- `maxRetriesPerModel = 0` cho `isAiAssistant` (không tự động retry trên cùng model).
- **Không** fallback sau `AbortError` (timeout), `429`, `404`/`400` (`INVALID_MODEL`), hoặc khi `remainingBudgetMs < 6000ms`.
- Chỉ fallback sang `candidateModels[1]` khi `candidateModels[0]` trả `HTTP 503` **và** thời gian còn lại trong ngân sách 20s đạt tối thiểu `6000ms`.

---

## 7. Kết quả kiểm thử & Ảnh hưởng tới OCR
- **`dart analyze lib test/flexible_scheduling_and_ai_assistant_test.dart`:** **0 errors, 0 warnings** (6 `info` lint).
- **`flutter test test/flexible_scheduling_and_ai_assistant_test.dart`:** **22/22 tests passed** (bao gồm test mới cho `HTTP 504 TIMEOUT` không chứa chữ "phân tích ảnh", `502 INVALID_MODEL`, `503 UPSTREAM_UNAVAILABLE`, `429` không auto-retry, client timeout `30s > 20s`).
- **OCR & AI Timetable Regression (`flutter test test/phase6d_ai_timetable_test.dart test/phase7b_1_ai_exam_and_subject_import_test.dart test/phase7c_ai_study_plan_test.dart`):** **52/52 tests passed** — không có regression nào đối với OCR.
- **Lưu ý môi trường local:** `deno` CLI chưa cài trên máy nên phần TypeScript của Edge Function được kiểm tra kỹ bằng review mã nguồn (chưa chạy `deno test` / `deno check` cục bộ).

---

## 8. Những việc còn cần kiểm tra trên Production (khi bạn cho phép deploy)
1. Deploy lại Edge Function `analyze-timetable-image` (`npx supabase functions deploy analyze-timetable-image --no-verify-jwt`).
2. Thực hiện 1 request Gemini thật với AI Assistant để xác nhận `thinkingLevel: "low"` phản hồi dưới 20s, trả JSON đúng schema tiếng Việt và cập nhật quota `ai_assistant_usage_logs` chính xác.
3. Kiểm tra Supabase Dashboard Logs để xác nhận `gemini-3.8-flash` (hoặc `GEMINI_MODEL`) hoạt động ổn định với `thinkingLevel: "low"`.
