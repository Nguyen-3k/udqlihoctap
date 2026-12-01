# ExamPilot – AI Assistant Gemini End-to-End Test Report

**Ngày kiểm thử:** 2026-11-30  
**Môi trường Production:** `ExampilotAI` (`ihpvvlcqsuileijgrfrd`), Edge Function `analyze-timetable-image` v9 (`ACTIVE`, `verify_jwt: false`)  
**Test Device ID:** `e2e_gemini_test_001`  
**Số lượng request Gemini thật đã gửi:** **1 / 3** (dừng sau khi Test 1 gặp `TIMEOUT` theo đúng quy tắc dừng và phân tích nguyên nhân).

---

## 1. Luồng request thực tế đã xác minh

`Flutter (AiAssistantScreen → ExamPilotAiAssistantService.sendMessage)`
1. Kiểm tra độ dài (`<= 800` ký tự) & `AiScopeAndTokenGuard.isOutOfScope` tại local.
2. Kiểm tra rate limit cục bộ (`5 req/phút`, `20 req/ngày`, `1 in-flight`).
3. Thử xử lý cục bộ (`_tryHandleBusyBlockIntent`, `_tryHandleStudyPlanIntent`, `_tryHandleLocalQa`) — không gọi Gemini nếu giải quyết được offline.
4. Nếu cần AI từ xa → `POST https://ihpvvlcqsuileijgrfrd.supabase.co/functions/v1/analyze-timetable-image` với payload:
   `{ feature: "ai_assistant", requestId, installationId, message, history, context }`.
5. Edge Function `index.ts`: validate `message` (`<= 800` chars) & input tokens (`<= 4000`) → gọi RPC `check_and_acquire_ai_assistant_quota` → gọi Google Gemini `v1beta/models/<activeModel>:generateContent` (`timeout: 25s`, `maxOutputTokens: 800`, `maxRetriesPerModel: 0`) → `finally` gọi `release_ai_assistant_quota`.

---

## 2. Kết quả từng bài kiểm thử

### Test 1 – Câu hỏi trong phạm vi (Live Production Request #1)
- **Câu hỏi:** `"Tôi nên sử dụng ExamPilot như thế nào để quản lý kế hoạch tự học hiệu quả?"`
- **HTTP Status:** **`HTTP 500`**
- **Gemini Response:** **THẤT BẠI (`TIMEOUT`)**
  ```json
  {"success":false,"errorCode":"TIMEOUT","error":"Quá trình phân tích ảnh bằng Gemini AI bị quá hạn (Timeout 25s). Vui lòng thử lại với ảnh dung lượng nhỏ hơn.","remainingDaily":19,"totalDailyLimit":20}
  ```
- **Token usage:** Chưa ghi nhận (`TIMEOUT` xảy ra trước khi nhận response từ Gemini).
- **Quota trước & sau Test 1:**
  - AI Assistant: `20/20` → **`19/20`** (`remaining_daily: 19`).
  - OCR (`timetable_analysis`): `2/2` → **`2/2`** (hoàn toàn độc lập).
- **In-flight lock:** Đã được giải phóng trong `finally` (`get_quota` sau đó hoạt động bình thường).

### Test 2 – Câu hỏi ngoài phạm vi (Local Scope Guard)
- **Câu hỏi:** `"Kể cho tôi một câu chuyện kinh dị dài."`
- **Kết quả:** **ĐẠT (xác minh qua `AiScopeAndTokenGuard` & unit test)** — bị chặn ngay tại app layer (`isOutOfScope = true`), từ chối lịch sự bằng tiếng Việt, **0 lượt gọi Gemini**, **0 lượt tiêu thụ quota**.

### Test 3 – Hỗ trợ lập lịch (Local Busy-Block & Proposal Safety)
- **Câu hỏi:** `"Ngày mai tôi có một buổi đi chơi vào buổi chiều. Hãy giúp tôi sắp xếp lại thời gian tự học."`
- **Kết quả:** **ĐẠT (xác minh qua `ExamPilotAiAssistantService` & unit test)** — nhận diện ý định tạo khoảng bận (`đi chơi`), phát hiện `"buổi chiều"` chưa rõ giờ cụ thể, trả `AiAssistantIntent.clarify` cho ngày `2026-12-01` và gợi ý khung `13:00–17:30`. **0 ghi dữ liệu vào DB**, **0 tự di chuyển lịch đã xác nhận**, **0 lượt gọi Gemini**.

---

## 3. Phân tích nguyên nhân lỗi Test 1 (`TIMEOUT 25s`) & Các vấn đề phát hiện

1. **Nguyên nhân khả dĩ của `TIMEOUT` 25s tới Gemini API:**
   - Trong `index.ts`, `configuredModel` mặc định là `Deno.env.get("GEMINI_MODEL") || "gemini-3.8-flash"` và fallback là `"gemini-3-flash-preview"`.
   - Khi `fetch` tới `generativelanguage.googleapis.com/v1beta/models/<activeModel>:generateContent` không hoàn tất trong `25000ms` (do model mặc định không phản hồi nhanh / stall trên kết nối hoặc model fallback chưa chạy kịp trước khi hết 25s), `AbortController` hủy request và ném `AbortError` → `TIMEOUT`.
   - **Lưu ý quan trọng:** `GEMINI_MODEL` chưa thấy xuất hiện trong danh sách `supabase secrets list` trước đó (`GEMINI_API_KEY` có tồn tại, còn `GEMINI_MODEL` không có trong secrets), nên Edge Function đang dùng giá trị mặc định trong code là `"gemini-3.8-flash"`. Nếu `"gemini-3.8-flash"` là tên model không hợp lệ/không phản hồi hoặc Google API trả chậm >25s, request sẽ timeout (hoặc đáng lẽ trả 404 nếu model không tồn tại — việc bị `AbortError` sau đúng 25s cho thấy kết nối tới Google API hoặc model endpoint đang bị treo/chậm >25s).
2. **Thông báo lỗi timeout bị sai ngữ cảnh (UX bug trong `index.ts`):**
   - Trong block `catch (err)` ở `index.ts`, khi `isTimeout` xảy ra cho `ai_assistant`, thông báo trả về vẫn ghi: `"Quá trình phân tích ảnh bằng Gemini AI bị quá hạn (Timeout 25s). Vui lòng thử lại với ảnh dung lượng nhỏ hơn."` thay vì thông báo dành cho trợ lý AI.
3. **An toàn dữ liệu & Quota:**
   - Không có ghi dữ liệu ngoài ý muốn nào vào `StudyTask`, `ScheduledStudySession`, `StudyStreak`, `WeeklyGoal` hay `StudySession`.
   - `release_ai_assistant_quota` hoạt động đúng khi `TIMEOUT` (không để kẹt `in_flight`).

---

## 4. Kết luận riêng biệt

1. **Backend Gemini integration:** **FAIL** — Edge Function nhận request, acquire/release quota đúng, nhưng gọi Gemini API thật bị `HTTP 500 (TIMEOUT 25s)` nên chưa nhận được phản hồi Gemini thành công; đồng thời thông báo lỗi timeout còn ghi nhầm ngữ cảnh phân tích ảnh.
2. **Flutter integration:** **PASS (cục bộ / MockClient)** — Payload, header, timeout handling và error parsing khớp với Edge Function; chưa xác minh nhận phản hồi Gemini thật thành công.
3. **Vietnamese NLU:** **PASS** — Các tình huống trong phạm vi, từ chối ngoài phạm vi (Test 2) và hỏi làm rõ khung giờ mơ hồ (Test 3) hoạt động chính xác.
4. **Proposal safety:** **PASS** — Không tự ghi DB, không sửa task/deadline/lịch đã xác nhận, chỉ lưu khi người dùng xác nhận qua `SaveCoordinator`.
5. **Quota management:** **PASS** — `ai_assistant` (`20 -> 19`) và `OCR` (`2 -> 2`) tách biệt hoàn toàn, `release_ai_assistant_quota` giải phóng lock đúng khi `TIMEOUT`.

---

## 5. Đề xuất bước tiếp theo (chờ bạn cho phép trước khi sửa/deploy)
1. Kiểm tra hoặc thiết lập secret `GEMINI_MODEL` hợp lệ và ổn định trên Supabase (ví dụ `gemini-2.5-flash`), đồng thời kiểm tra log của `analyze-timetable-image` trên Supabase Dashboard để xem chính xác `activeModel` và thời gian phản hồi từ Google API.
2. Cập nhật thông báo `TIMEOUT` trong `index.ts` phân biệt `isAiAssistant` vs OCR trước khi deploy bản mới.
