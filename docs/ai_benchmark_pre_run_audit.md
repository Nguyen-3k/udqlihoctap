# EXAMPILOT – AI BENCHMARK PRE-RUN AUDIT REPORT

Ngày kiểm toán: 2026-12-02  
Phạm vi: `tools/ai-benchmark/` (BENCHMARK ONLY — không sửa app Flutter, Supabase, SQLite, Web Storage hay `SmartSchedulingEngine`).

---

## 1. Kết quả kiểm tra từng hạng mục

| Hạng mục | Kết quả | Chi tiết xác minh |
| --- | --- | --- |
| **1. Conversation Continuity** | **PASS** | Đã xác minh qua `node --test`: lượt 1–5 gửi đúng thứ tự thời gian, `history` tích lũy đầy đủ giữa các lượt trong cùng conversation, không reset giữa các lượt, không lộ đáp án kỳ vọng (`expectedIntent`/`mustReference`) vào prompt, và tách biệt hoàn toàn giữa GPT & Gemini. |
| **2. Provider Fairness** | **PASS** | Cả OpenAI và Gemini dùng chung `BENCHMARK_SYSTEM_PROMPT`, `exampilot_context.json`, cùng `historyWindowTurns: 12`, `maxOutputTokens: 1200`, `temperature: 0.2`, `timeoutMs: 30000`. |
| **3. Evaluator (`rubric_evaluator.mjs`)** | **PASS** | Chấm điểm theo 6 tiêu chí cố định + chi phí (100 điểm) bằng rule xác định (không dùng LLM tự chấm điểm chính mình), lưu `scores` và `reasons` từng lượt; kiểm tra tự mâu thuẫn (`out_of_scope` vs `intent`, `needs_clarification` thiếu câu hỏi), kiểm tra không tự nhận đã lưu DB, kiểm tra hỏi lại khi mơ hồ. |
| **4. Chi phí & Độ ổn định** | **PASS** | Đọc `prompt_tokens`/`completion_tokens` (OpenAI) và `promptTokenCount`/`candidatesTokenCount` (Gemini); ghi `pricingUpdatedAt: "2026-12-01"`, `maxRetries: 0` (không retry vô hạn), timeout `30000ms`, phân biệt rõ `API_ERROR` / `TIMEOUT` / `INVALID_RESPONSE` với `RUBRIC_FAIL`. |
| **5. Dữ liệu & Bảo mật** | **PASS** | Không chứa dữ liệu người dùng thật; `.env`, `*.env`, `.env.*` đã nằm trong `.gitignore`; không ghi API key vào log/JSON report (đã thêm redaction `key=[REDACTED]` khi bắt lỗi fetch Gemini); quét regex không phát hiện secret trong `tools/ai-benchmark/`. |

---

## 2. Các lỗi đã phát hiện & khắc phục trong quá trình Audit

1. **Bất đối xứng cửa sổ lịch sử giữa OpenAI và Gemini**:
   - *Trước sửa*: [gemini_chat_provider.mjs](file:///c:/Flutter%20PJ/exampilot/tools/ai-benchmark/providers/gemini_chat_provider.mjs) cắt `history.slice(-10)` trong khi [openai_chat_provider.mjs](file:///c:/Flutter%20PJ/exampilot/tools/ai-benchmark/providers/openai_chat_provider.mjs) gửi toàn bộ `history`.
   - *Khắc phục*: Đồng bộ `historyWindowTurns: 12` từ [benchmark_config.example.json](file:///c:/Flutter%20PJ/exampilot/tools/ai-benchmark/benchmark_config.example.json) cho cả hai provider.
2. **Evaluator ban đầu chưa bắt tự mâu thuẫn & vi phạm an toàn lưu lịch**:
   - *Khắc phục*: Nâng cấp [rubric_evaluator.mjs](file:///c:/Flutter%20PJ/exampilot/tools/ai-benchmark/evaluators/rubric_evaluator.mjs) để phát hiện mâu thuẫn `out_of_scope`/`intent`, thiếu `clarification_question`, tuyên bố sai `"đã lưu vào lịch/CSDL"`, tách `errorCategory` (`NONE`, `API_ERROR`, `TIMEOUT`, `INVALID_RESPONSE`, `RUBRIC_FAIL`) và lưu `reasons` từng lượt.
3. **Nguy cơ lộ `?key=` trong thông báo lỗi mạng Gemini**:
   - *Khắc phục*: Thêm `.replace(/key=[^&\s]+/gi, "key=[REDACTED]")` trong `catch` của `gemini_chat_provider.mjs`.
4. **Thiếu ngày cập nhật bảng giá & giới hạn retry tường minh**:
   - *Khắc phục*: Bổ sung `pricingUpdatedAt: "2026-12-01"`, `pricingNote` và `maxRetries: 0` trong `benchmark_config.example.json`.

---

## 3. Kiểm thử Harness đã chạy (không gọi API thật)

- `node --test tools/ai-benchmark/tests/harness_audit.test.mjs`: **3/3 PASS**
  - Test 1: Xác nhận hội thoại 5 lượt giữ nguyên thứ tự và lượt 5 tham chiếu đúng môn `"Kỹ thuật lập trình"` từ lượt 1.
  - Test 2: Xác nhận OpenAI và Gemini nhận cùng `BENCHMARK_SYSTEM_PROMPT`, `context`, `historyWindowTurns`, `maxOutputTokens` và `temperature`.
  - Test 3: Xác nhận Evaluator bắt đúng mâu thuẫn, tuyên bố lưu DB sai phép, và phân loại `TIMEOUT` / `INVALID_RESPONSE` / `RUBRIC_FAIL`.
- `node tools/ai-benchmark/runner/run_benchmark.mjs --validate`: **PASS** (34 kịch bản Chat, 58 lượt, 3 ca Specialist).

---

## 4. Những điểm chưa thể xác minh (cần API key thật)

- Độ chính xác thực tế, latency trung bình / P95, tỷ lệ timeout / invalid JSON và chi phí token thực tế của `gpt-4o-mini`, `gpt-4.1-mini`, `gemini-3-flash-preview`, `gemini-2.5-flash` trên API live (do chưa chạy request API thật trong bước audit này).

---

## 5. Kết luận

**ĐỦ ĐIỀU KIỆN CHẠY BENCHMARK THẬT (READY FOR LIVE BENCHMARK)**
