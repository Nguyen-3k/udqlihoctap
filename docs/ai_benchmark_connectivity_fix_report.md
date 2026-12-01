# EXAMPILOT – AI BENCHMARK PROVIDER CONNECTIVITY FIX REPORT

Ngày thực hiện: 2026-12-02  
Phạm vi: `tools/ai-benchmark/` và `docs/` (BENCHMARK ONLY — không sửa Flutter app, `SmartSchedulingEngine`, SQLite/Web Storage hay Supabase Production).

---

## 1. Kết quả điều tra nguyên nhân gốc (`latest_benchmark_run.json` lúc `2026-12-01T17:58:27.495Z`)

1. **OpenAI Chat (`gpt-4o-mini`, `gpt-4.1-mini`)**:
   - Runner **có thực thi** cả 2 model OpenAI, nhưng toàn bộ 58/58 lượt trả về **`HTTP_401`** (`avgLatencyMs: 266ms` / `273ms`) do `OPENAI_API_KEY` không hợp lệ/hết hạn/chưa được cấp quyền.
   - Runner cũ vẫn gửi đủ 58 x 2 = 116 request thất bại liên tiếp và gán nhầm trạng thái tổng **`COMPLETED`** cùng `totalScore: 5` (do cộng điểm chi phí khi token = 0).
2. **Gemini 3 Flash Preview (`gemini-3-flash-preview`)**:
   - Gọi endpoint `https://generativelanguage.googleapis.com/v1beta/models/gemini-3-flash-preview:generateContent`.
   - Kết quả 58 lượt: **`HTTP_429` (46 lượt), `HTTP_503` (10 lượt), `TIMEOUT` (2 lượt, timeout 30s ở tầng `AbortController` của `gemini_chat_provider.mjs`)** — phản ánh giới hạn rate-limit/quota của API key preview và quá tải upstream, nhưng runner cũ không lưu response body để chẩn đoán.
3. **Gemini 2.5 Flash Chat & Specialist (`gemini-2.5-flash`)**:
   - Cả 58 lượt Chat và 3 ca Specialist đều trả về **`HTTP_404`** (~82–101ms) trên `v1beta/models/gemini-2.5-flash:generateContent`.
   - Endpoint `v1beta/models/gemini-2.5-flash:generateContent` khớp tài liệu chính thức của Google Gemini API, nhưng vì provider cũ bỏ qua `raw?.error?.message` khi gán lỗi nên chưa lưu thông điệp 404 cụ thể từ Google (cần chạy lại `--mode=smoke` để ghi lại body lỗi 404 đã redaction).
4. **Lỗi thống kê & trạng thái ở Harness cũ**:
   - Gán cứng `status: "COMPLETED"` dù `successRate: 0%`.
   - Gán `totalInputTokens: 0`, `totalOutputTokens: 0`, `estimatedCostPer100ConversationsUsd: 0` và `totalScore: 5` khi không có phản hồi hợp lệ.
   - Tính P95 trên cả các request lỗi/timeout (`30000ms`) thay vì chỉ trên request HTTP 200 hợp lệ.

---

## 2. Các file đã sửa / bổ sung trong `tools/ai-benchmark/`

- [http_diagnostics.mjs](file:///c:/Flutter%20PJ/exampilot/tools/ai-benchmark/providers/http_diagnostics.mjs): Chuẩn hóa phân loại lỗi (`AUTH_ERROR`, `CONFIG_ERROR`, `QUOTA_ERROR`, `UPSTREAM_ERROR`, `TIMEOUT`, `NETWORK_ERROR`, `INVALID_RESPONSE`), trích `errorDetail` giới hạn 300 ký tự và redaction toàn bộ `key=`, `Bearer`, `sk-`, `AIza`.
- [openai_chat_provider.mjs](file:///c:/Flutter%20PJ/exampilot/tools/ai-benchmark/providers/openai_chat_provider.mjs), [gemini_chat_provider.mjs](file:///c:/Flutter%20PJ/exampilot/tools/ai-benchmark/providers/gemini_chat_provider.mjs), [gemini_specialist_provider.mjs](file:///c:/Flutter%20PJ/exampilot/tools/ai-benchmark/providers/gemini_specialist_provider.mjs):
  - Truyền Gemini API key qua header `x-goog-api-key` thay vì query string `?key=`.
  - Ghi nhận `endpoint`, `httpStatus`, `errorCategory`, `errorDetail` đã redaction; trả `null` thay vì `0` khi không có `usage`.
- [rubric_evaluator.mjs](file:///c:/Flutter%20PJ/exampilot/tools/ai-benchmark/evaluators/rubric_evaluator.mjs):
  - Không chấm điểm chất lượng (`totalScore: null`, `avgLatencyMs: null`, `p95LatencyMs: null`) khi `validResponses === 0`.
  - Trả `"unknown"` cho `totalInputTokens`, `totalOutputTokens`, `estimatedCostPer100ConversationsUsd` khi thiếu usage.
  - Tính P95 theo nearest-rank **chỉ trên các request HTTP 200 hợp lệ** (`p95Method`).
  - Tách riêng `apiErrorRate` và `rubricFailureRate`.
- [run_benchmark.mjs](file:///c:/Flutter%20PJ/exampilot/tools/ai-benchmark/runner/run_benchmark.mjs):
  - Thay `COMPLETED` bằng `PASS` / `PARTIAL` / `FAILED` / `BLOCKED` / `ERROR`.
  - Dừng sớm (circuit breaker) khi gặp `AUTH_ERROR` (`401`/`403`) hoặc `CONFIG_ERROR` (`404`/`400`), không spam các lượt còn lại.
  - Bổ sung **`--mode=smoke`** (tối đa 1 request/model, không chạy 58 lượt).
- [harness_audit.test.mjs](file:///c:/Flutter%20PJ/exampilot/tools/ai-benchmark/tests/harness_audit.test.mjs): Bổ sung test xác minh `null` score/latency và `"unknown"` tokens/cost khi 0 request thành công.

---

## 3. Kết quả kiểm tra (không chạy full benchmark 58 lượt)

| Kiểm tra | Kết quả | Chi tiết |
| --- | --- | --- |
| `node --test tools/ai-benchmark/tests/harness_audit.test.mjs` | **PASS (4/4)** | Kiểm tra continuity 5 lượt, fairness, evaluator & zero-success metrics |
| `node tools/ai-benchmark/runner/run_benchmark.mjs --validate` | **PASS** | 34 kịch bản Chat (58 lượt), 3 ca Specialist hợp lệ |
| Kiểm tra UTF-8 & mojibake (`benchmark_config.example.json`, `chat_scenarios.json`, `latest_benchmark_run.json`) | **PASS** | UTF-8 hợp lệ, 0 mojibake |
| `node tools/ai-benchmark/runner/run_benchmark.mjs --mode=smoke` | **BLOCKED (An toàn)** | Ghi [latest_smoke_test.json](file:///c:/Flutter%20PJ/exampilot/tools/ai-benchmark/reports/latest_smoke_test.json): OpenAI & Gemini đều `BLOCKED` do chưa set `OPENAI_API_KEY` / `GEMINI_API_KEY` trong phiên hiện tại |

---

## 4. Provider còn BLOCKED / Chưa xác minh live & Giới hạn

- **OpenAI Chat (`gpt-4o-mini`, `gpt-4.1-mini`)**: Cần cấp `OPENAI_API_KEY` hợp lệ và chạy `--mode=smoke` để xác nhận hết `HTTP_401`.
- **Gemini Chat (`gemini-3-flash-preview`, `gemini-2.5-flash`) & Specialist (`gemini-2.5-flash`)**: Cần cấp `GEMINI_API_KEY` và chạy `--mode=smoke` để xem thông điệp 404/429 đã redaction từ Google trước khi chạy full benchmark.

---

## 5. Xác nhận phạm vi

- Không gọi Supabase Production, không sửa Flutter application, không sửa `SmartSchedulingEngine`, không sửa SQLite/Web Storage, không commit/push và không build APK.
- Đang dừng lại chờ người dùng cấp API key hợp lệ để chạy `node tools/ai-benchmark/runner/run_benchmark.mjs --mode=smoke` trước khi chạy benchmark đầy đủ.
