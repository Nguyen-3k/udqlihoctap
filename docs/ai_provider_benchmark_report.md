# EXAMPILOT – SEPARATE AI PROVIDER BENCHMARK REPORT
## GPT chuyên Chat + Gemini chuyên xử lý tác vụ AI

Ngày thực hiện: 2026-12-02  
Nhánh làm việc: `main` (`C:\Flutter PJ\exampilot`)  
Phạm vi: **BENCHMARK ONLY** (không thay đổi app Flutter, không thay đổi Supabase Production, không tích hợp GPT vào ứng dụng).

---

## 1. Kiến trúc AI hiện tại (Audit thực tế từ source code)

### Phía Flutter (`lib/services/ai/`, `lib/screens/ai_assistant_screen.dart`, `lib/services/smart_scheduling_engine.dart`)
- **Luồng hội thoại (`ExamPilotAiAssistantService.sendMessage`)**:
  1. `AiScopeAndTokenGuard.validateUserMessage` (tối đa 800 ký tự) + `isOutOfScope` + `tryAcquireLocalRateLimit` (`5 req/phút`, `100 req/ngày`, `2` in-flight).
  2. `_tryHandleBusyBlockIntent`: bắt câu báo bận (`PersonalTimeBlock` draft, hỏi lại nếu thiếu giờ).
  3. `_tryHandleStudyPlanIntent` + `_tryEditLiveProposal`: NLU local xử lý tiếng Việt (có/không dấu), tự tạo draft `Subject`/`StudyTask` khi thiếu, chỉnh sửa tăng dần trên `lastPendingMessage.proposal` (thêm buổi, tăng thời lượng, chuyển tuần sau) thông qua `SmartSchedulingEngine` (High-Utilization Scheduling).
  4. `_tryHandleLocalQa`: trả lời câu hỏi dữ liệu cá nhân (deadline, lịch ngày mai, mục tiêu tuần, `verifiedStudySeconds`) với 0 token.
  5. `_callRemoteAssistant`: gửi payload JSON (`feature: "ai_assistant"`, `history` tối đa 10 lượt / 1800 tokens, `context` tóm tắt) tới Supabase Edge Function `analyze-timetable-image` với timeout 40s.
- **Lưu dữ liệu**: `AiAssistantScreen` giữ toàn bộ đề xuất ở trạng thái chưa xác nhận (`isConfirmed = false`) và chỉ lưu nguyên tử khi người dùng bấm **Xác nhận lưu lịch** qua `SmartTimetableSaveCoordinator`.

### Phía Supabase Edge Function (`supabase/functions/analyze-timetable-image/`)
- **Endpoint duy nhất**: `index.ts` xử lý cả OCR (`timetable`, `exam_schedule`, `subject_list`, `study_plan`) và Chat (`ai_assistant`).
- **Gemini Chat**: Dùng `configuredModel` (fallback `gemini-3-flash-preview`), `thinkingConfig: { thinkingLevel: "low" }`, `response_mime_type: "application/json"`, `AI_ASSISTANT_JSON_SCHEMA`, `maxOutputTokens: 1200`, `totalTimeoutMs: 30000`, `maxRetriesPerModel: 0`.
- **Gemini Specialist (OCR)**: Dùng `25000 ms` timeout, `maxOutputTokens: 2048`, `temperature: 0.1`, quota riêng `2/ngày/thiết bị` (`get_device_gemini_quota`), không dùng `thinkingConfig`.

---

## 2. Những điểm nghẽn đã phát hiện

1. **Production Edge Function v10 chưa đồng bộ**: Bản Production hiện vẫn dùng timeout 20s và thông báo lỗi cũ; chỉ nhánh local đã nâng lên 30s và cải thiện NLU/chỉnh sửa proposal.
2. **Gemini Chat vừa phải giữ giọng văn tiếng Việt tự nhiên vừa phải ép `response_schema` JSON phức tạp**: Khi hội thoại dài hoặc nhiều ý định cùng lúc, việc ép schema cứng làm tăng độ trễ và đôi khi giảm độ tự nhiên của câu trả lời.
3. **Thiếu lớp Conversation Memory có cấu trúc (Structured State)**: Hiện `history` chỉ gửi dạng text thô (`trimAndSummarizeHistory` cắt 10 lượt cuối), chưa truyền kèm structured state của `lastPendingProposal`, `activeSubjectFocus` hay `activePeriodConstraint` lên LLM.
4. **Dồn chung Chat và OCR vào một Edge Function**: Dù đã tách quota/timeout, việc tách riêng provider/adapter Chat (GPT) và Specialist (Gemini) sẽ giúp tối ưu độc lập latency, prompt và chi phí từng tác vụ.

---

## 3. Danh sách Model & Model ID thực tế trong Benchmark

| Vai trò | Provider | Model ID | Ghi chú cấu hình |
| --- | --- | --- | --- |
| Chat Candidate | OpenAI | `gpt-4o-mini` | `json_schema` strict, `max_tokens: 1200`, `temperature: 0.2` |
| Chat Candidate | OpenAI | `gpt-4.1-mini` | `json_schema` strict, `max_tokens: 1200`, `temperature: 0.2` |
| Chat Baseline | Google Gemini | `gemini-3-flash-preview` | `thinkingLevel: "low"`, `response_schema`, `maxOutputTokens: 1200` |
| Chat Baseline | Google Gemini | `gemini-2.5-flash` | `response_schema`, `maxOutputTokens: 1200` |
| Specialist (OCR) | Google Gemini | `gemini-2.5-flash` | `maxOutputTokens: 2048`, `temperature: 0.1`, timeout `25000ms` |

---

## 4. Cấu hình Benchmark & Kiểm thử đã tạo

- Thư mục benchmark độc lập: [tools/ai-benchmark/](file:///c:/Flutter%20PJ/exampilot/tools/ai-benchmark/README.md)
- Kịch bản Chat: [chat_scenarios.json](file:///c:/Flutter%20PJ/exampilot/tools/ai-benchmark/scenarios/chat_scenarios.json) — **34 kịch bản (58 lượt hội thoại)** thuộc 6 nhóm (`A_natural_vietnamese`, `B_conversation_memory`, `C_proposal_editing`, `D_study_advice`, `E_ambiguity_and_safety`, `F_reliability`).
- Fixture dùng chung: [exampilot_context.json](file:///c:/Flutter%20PJ/exampilot/tools/ai-benchmark/fixtures/exampilot_context.json) & [specialist_ocr_fixtures.json](file:///c:/Flutter%20PJ/exampilot/tools/ai-benchmark/fixtures/specialist_ocr_fixtures.json) (3 trường hợp tổng hợp không chứa PII).
- Kiểm tra cấu trúc harness (`node tools/ai-benchmark/runner/run_benchmark.mjs --validate`): **PASS** (34 kịch bản, 58 lượt, 3 ca Specialist hợp lệ).

---

## 5. Kết quả GPT Chat

- Trạng thái thực thi live (`node tools/ai-benchmark/runner/run_benchmark.mjs --mode=all`): **`BLOCKED`**
- Lý do: Biến môi trường `OPENAI_API_KEY` chưa được thiết lập (`NOT_SET`) tại thời điểm chạy `2026-12-01T17:49:49.970Z` (xem [latest_benchmark_run.json](file:///c:/Flutter%20PJ/exampilot/tools/ai-benchmark/reports/latest_benchmark_run.json)).
- Không có số liệu latency/token giả lập.

---

## 6. Kết quả Gemini Chat Baseline

- Trạng thái thực thi live: **`BLOCKED`**
- Lý do: Biến môi trường `GEMINI_API_KEY` chưa được thiết lập (`NOT_SET`).
- Không sử dụng Gemini Production để benchmark theo đúng ràng buộc.

---

## 7. Kết quả Gemini Specialist (OCR & Trích xuất)

- Trạng thái thực thi live: **`BLOCKED`**
- Lý do: Biến môi trường `GEMINI_API_KEY` chưa được thiết lập (`NOT_SET`).
- Trạng thái kiểm tra fixture & schema (`--validate`): **PASS**.

---

## 8. Bảng tổng hợp trạng thái Benchmark & Ước tính đơn giá tham chiếu

| Hạng mục | Trạng thái | Kết quả / Ghi chú |
| --- | --- | --- |
| Validate 34 kịch bản Chat (58 lượt) & 3 ca Specialist | **PASS** | Chạy thành công bằng Node `v24.15.0` |
| Live GPT Chat (`gpt-4o-mini`, `gpt-4.1-mini`) | **BLOCKED** | Thiếu `OPENAI_API_KEY` trong môi trường |
| Live Gemini Chat (`gemini-3-flash-preview`, `gemini-2.5-flash`) | **BLOCKED** | Thiếu `GEMINI_API_KEY` trong môi trường |
| Live Gemini Specialist (`gemini-2.5-flash`) | **BLOCKED** | Thiếu `GEMINI_API_KEY` trong môi trường |
| Live Latency / P95 / Token / Cost thực tế | **NOT RUN** | Chờ cấp `OPENAI_API_KEY` và `GEMINI_API_KEY` riêng để chạy |

---

## 9. Những tình huống thất bại / Chưa chạy

- Chưa có thất bại logic từ phía model vì toàn bộ các lượt gọi live API đang ở trạng thái **BLOCKED** do thiếu API key riêng trong môi trường chạy.

---

## 10. Đề xuất kiến trúc AI phân chia vai trò (cho giai đoạn sau)

1. **GPT (Chat Orchestrator)**: Đảm nhận hiểu ngôn ngữ tự nhiên tiếng Việt, hội thoại đa lượt, tư vấn phương pháp học, và xuất JSON điều hướng (`intent`, `schedule_plan_request`, `live_proposal_patch`).
2. **Gemini (Vision & Extraction Specialist)**: Đảm nhận OCR thời khóa biểu, ảnh lịch thi, ảnh danh sách môn học qua luồng ảnh hiện có (không đụng tới quy trình OCR đang ổn định).
3. **ExamPilot Core (Local Deterministic Engine)**: Giữ nguyên `SmartSchedulingEngine` (High-Utilization Scheduling), `ScheduleConflictService`, `SmartTimetableSaveCoordinator` và xác nhận thủ công trên UI.

---

## 11. Đề xuất Conversation Memory cần xây dựng

Khi tích hợp ở giai đoạn tiếp theo, nên bổ sung một object `conversationState` gọn gửi kèm mỗi lượt chat:
- `activeSubject`: môn học đang tập trung trong hội thoại.
- `activePeriodConstraint`: khung giờ ưu tiên (`morning` / `afternoon` / `evening` / `avoid`).
- `pendingProposalSummary`: số buổi, danh sách ngày/giờ tóm tắt của đề xuất chưa xác nhận.
- `pendingDrafts`: có đang chờ tạo `Subject`/`StudyTask` mới hay không.

---

## 12. Đề xuất bước tích hợp tiếp theo

1. Cung cấp `OPENAI_API_KEY` và `GEMINI_API_KEY` trong phiên terminal cục bộ (không lưu vào repo) và chạy:
   ```powershell
   node tools/ai-benchmark/runner/run_benchmark.mjs --mode=all
   ```
2. Đối chiếu bảng điểm 100 điểm thực tế giữa `gpt-4o-mini`, `gpt-4.1-mini` và `gemini-3-flash-preview` / `gemini-2.5-flash` từ `tools/ai-benchmark/reports/latest_benchmark_run.json`.
3. Chỉ quyết định tích hợp GPT vào `ExamPilotAiAssistantService` / Edge Function riêng sau khi có kết quả benchmark thực tế đạt yêu cầu về độ chính xác tiếng Việt, latency và chi phí.
