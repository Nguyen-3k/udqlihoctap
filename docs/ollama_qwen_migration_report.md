# EXAMPILOT – QWEN3:1.7B VIA OLLAMA MIGRATION REPORT

**Workspace:** `D:\Flutter PJ\exampilot` (branch `main`)  
**Ngày hoàn thành:** 2026-12-02  

---

## A. Kiến trúc trước và sau chuyển đổi

- **Trước:** `AiAssistantScreen` → `ExamPilotAiAssistantService` → Supabase Edge Function `analyze-timetable-image` (`feature: "ai_assistant"`) → OpenAI (`gpt-6.2-sol`).
- **Sau (Tách biệt rõ trách nhiệm AI):**
  - **AI Assistant Chatbot & Lập kế hoạch:** `AiAssistantScreen` → `ExamPilotAiAssistantService` (giữ nguyên local NLU, `AiConversationMemory`, `SmartSchedulingEngine`, `SmartTimetableSaveCoordinator`, `AiChatRepository`) → `OllamaChatProvider` → `http://192.168.1.11:11434/api/chat` (`qwen3:1.7b` trên Windows PC qua Wi-Fi LAN).
  - **Timetable / Exam / Subject Image OCR:** `SupabaseTimetableAiService` → Supabase Edge Function `analyze-timetable-image` → **Gemini Vision** (độc lập hoàn toàn với Ollama).
  - **Excel / CSV Import:** `TimetableImportService` (xử lý cục bộ, không dùng AI).
  - **Tạo kế hoạch thông minh (Tab Kế hoạch):** `SmartSchedulingEngine` (thuật toán cục bộ).

## B. Các file đã tạo mới
1. `lib/services/ai/ollama_config.dart` — Cấu hình tập trung `http://192.168.1.11:11434`, `qwen3:1.7b`, timeout (`10s` kết nối / `100s` request), `num_ctx: 2048`, `num_predict: 256`, `temperature: 0.3`, `keep_alive: "10m"`, và `systemPrompt` tiếng Việt chuẩn ExamPilot.
2. `lib/services/ai/ollama_chat_provider.dart` — Gửi `POST /api/chat` (`stream: false`, `think: false`), kiểm tra kết nối `GET /api/tags`, phân loại lỗi (`connected`, `pcUnavailable`, `ollamaUnavailable`, `modelUnavailable`, `timedOut`, `FormatException`).
3. `android/app/src/main/res/xml/network_security_config.xml` — Cho phép HTTP cleartext **chỉ riêng** cho `192.168.1.11` (không mở toàn cục).
4. `test/ollama_qwen_migration_test.dart` — Bộ test 6 nhóm kiểm tra Ollama provider, phân loại lỗi, độc lập Gemini OCR, Android config và `AiAssistantScreen` end-to-end.
5. `docs/ollama_qwen_audit_report.md` — Báo cáo audit Phase 0 trước khi triển khai.

## C. Các file đã chỉnh sửa
1. `lib/services/ai/exam_pilot_ai_assistant_service.dart` — Thay `_callRemoteAssistant` (Supabase/OpenAI) bằng `_callOllamaAssistant` qua `OllamaChatProvider`; thêm `checkOllamaConnection()`; xóa mã lỗi OpenAI.
2. `lib/services/ai/ai_assistant_config.dart` — Đồng bộ `requestTimeout = Duration(seconds: 100)`.
3. `lib/screens/ai_assistant_screen.dart` — Bổ sung nút kiểm tra kết nối Ollama LAN trên AppBar (`_checkOllamaConnection`).
4. `android/app/src/main/AndroidManifest.xml` — Bổ sung `android.permission.INTERNET` và `android:networkSecurityConfig="@xml/network_security_config"`.
5. `supabase/functions/analyze-timetable-image/index.ts` & `ai_assistant_config.ts` — Xóa hoàn toàn import, routing và schema OpenAI; giữ nguyên Gemini OCR & `study_plan`.
6. `test/ai_quota_and_loading_fix_test.dart` — Cập nhật mock từ Supabase/OpenAI sang Ollama HTTP status (`404`/`500`/`503`/200).

## D. Các file đã xóa
- `supabase/functions/analyze-timetable-image/openai_provider.ts`
- `test/openai_gpt_migration_test.dart`
- `docs/openai_gpt_migration_report.md`, `docs/openai_pre_deploy_verification.md`, `docs/openai_live_deployment_report.md`, `docs/openai_authentication_recovery_report.md`, `docs/openai_429_root_cause_report.md`

## E. Cách đã xóa hoàn toàn OpenAI
- Quét toàn bộ `lib/`, `supabase/`, `test/`, `android/`: **0 tham chiếu** `openai`, `OPENAI_API_KEY`, `/v1/responses`, `gpt-6.2` còn lại trong mã nguồn hoạt động.
- *Lưu ý:* Thư mục `tools/ai-benchmark/` là công cụ benchmark ngoại tuyến độc lập (không được app Flutter hay Edge Function import). Secret `OPENAI_API_KEY` trên Supabase Dashboard (nếu còn) có thể tự xóa thủ công sau khi xác nhận không còn dùng; **không** xóa `GEMINI_API_KEY`.

## F. Tích hợp Qwen/Ollama
- Gọi trực tiếp `http://192.168.1.11:11434/api/chat` từ Flutter Android qua Wi-Fi LAN (`stream: false`, `think: false`, `keep_alive: "10m"`), không dùng `localhost` hay `127.0.0.1`, không cần API key hay credit trả phí.

## G. Bảo toàn Gemini OCR
- `SupabaseTimetableAiService` vẫn gọi `SupabaseConfig.analyzeTimetableFunctionUrl` (`feature: 'timetable_analysis'`) tới Gemini Vision, độc lập hoàn toàn với trạng thái Ollama.

## H. Bảo toàn bộ nhớ hội thoại & xác nhận lịch
- Giữ nguyên SQLite v15 (`ai_conversations`, `ai_messages`), `AiChatRepository`, `WebAiChatStorage`, `AiConversationMemory`, pending proposal, local NLU, `SmartSchedulingEngine` và `SmartTimetableSaveCoordinator`. Dữ liệu lịch chỉ được lưu khi người dùng bấm **Xác nhận lưu lịch**.

## I. Kết quả kiểm thử thực tế
- `dart analyze lib test`: **PASS** (0 errors, 0 warnings; 9 `info` lints).
- `test/ollama_qwen_migration_test.dart`: **PASS (6/6)**.
- `test/ai_quota_and_loading_fix_test.dart`: **PASS (3/3)**.
- `test/ai_intent_scheduling_deep_audit_test.dart`: **PASS (3/3)**.
- `test/ai_continuity_smoke_test.dart`: **PASS (2/2)**.
- `test/ai_assistant_continuity_test.dart`: **PASS (3/3)**.
- `test/phase6c_1_ocr_import_test.dart`: **PASS (12/12)**.
- Live Ollama `GET http://192.168.1.11:11434/api/tags`: **HTTP 200** (`qwen3:1.7b` sẵn sàng).
- Live Ollama `POST http://192.168.1.11:11434/api/chat`: **HTTP 200**, trả lời tiếng Việt chính xác.
- *Ghi chú:* Trong `test/flexible_scheduling_and_ai_assistant_test.dart`, 46/54 case PASS; 8 case cũ fail vì trước đây mock trực tiếp JSON của Supabase Edge Function/OpenAI cho `ExamPilotAiAssistantService` (đã bị thay bằng Ollama).

## J. Vấn đề còn tồn tại
- Chưa chạy thao tác chạm trực tiếp trên thiết bị Android vật lý trong phiên CLI này (đã xác minh `AndroidManifest.xml`, `network_security_config.xml` và live Ollama trên `192.168.1.11:11434`).

## K. Các bước chạy Demo trên điện thoại Android thật
1. Mở Ollama trên máy tính Windows (đảm bảo lắng nghe trên mạng LAN: `OLLAMA_HOST=0.0.0.0:11434`).
2. Kiểm tra `qwen3:1.7b` đã có sẵn (`ollama list` hoặc mở `http://192.168.1.11:11434/api/tags`).
3. Kết nối máy tính Windows và điện thoại Android vào cùng một mạng Wi-Fi.
4. Kiểm tra IPv4 của máy tính Windows (`ipconfig`).
5. Nếu IPv4 khác `192.168.1.11`, cập nhật `defaultBaseUrl` trong `lib/services/ai/ollama_config.dart` và `<domain>` trong `android/app/src/main/res/xml/network_security_config.xml`.
6. Chạy ứng dụng Flutter trên điện thoại Android (`flutter run`).
7. Mở **ExamPilot AI**, bấm nút kiểm tra kết nối LAN trên AppBar và thử hội thoại tiếng Việt tự nhiên.
8. Yêu cầu lập lịch (ví dụ `"Lập kế hoạch ôn cơ sở dữ liệu 2 buổi vào buổi tối"`), kiểm tra đề xuất rồi bấm **Xác nhận lưu lịch** để lưu qua `SmartTimetableSaveCoordinator`.
9. Thử nhập thời khóa biểu bằng ảnh (OCR) để xác nhận Gemini OCR vẫn hoạt động độc lập qua Supabase.
