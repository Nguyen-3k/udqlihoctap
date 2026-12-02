# EXAMPILOT – PHASE 0 AUDIT REPORT (OPENAI -> OLLAMA QWEN3:1.7B)

**Workspace:** `D:\Flutter PJ\exampilot`  
**Ngày kiểm tra:** 2026-12-02  

## 1. Các file & tham chiếu liên quan đến OpenAI
- `supabase/functions/analyze-timetable-image/openai_provider.ts` (OpenAI Responses API `/v1/responses`, `gpt-6.2-sol`, `OPENAI_API_KEY`).
- `supabase/functions/analyze-timetable-image/ai_assistant_config.ts` (`OPENAI_DEFAULT_MODEL`, `OPENAI_RESPONSES_ENDPOINT`, `OPENAI_AI_ASSISTANT_JSON_SCHEMA`).
- `supabase/functions/analyze-timetable-image/index.ts` (import `openai_provider.ts`, `AI_ASSISTANT_PROVIDER`, `OPENAI_API_KEY`, nhánh `useOpenAiForAssistant`).
- `lib/services/ai/exam_pilot_ai_assistant_service.dart` (gọi Edge Function `ai_assistant` và map mã lỗi `OPENAI_QUOTA_EXHAUSTED`, `OPENAI_SPEND_LIMIT_REACHED`, `PROVIDER_AUTH_ERROR`).
- `test/openai_gpt_migration_test.dart` (test mock OpenAI).
- `docs/openai_*.md` (5 báo cáo OpenAI trước đó).
- *Ghi chú:* `tools/ai-benchmark/` chứa các script benchmark ngoại tuyến độc lập (`openai_chat_provider.mjs`), không được ứng dụng Flutter hay Supabase Edge Function import.

## 2. Các file & luồng Gemini OCR / Excel Import được giữ nguyên
- **Image OCR (Thời khóa biểu, Lịch thi, Danh sách môn, Kế hoạch ôn thi):**
  - `lib/services/ai/timetable_ai_service.dart` (`SupabaseTimetableAiService`) → `SupabaseConfig.analyzeTimetableFunctionUrl` (`supabase/functions/analyze-timetable-image/index.ts`) → Gemini Vision (`GEMINI_API_KEY`).
  - `lib/services/image_timetable_importer.dart`, `lib/widgets/image_timetable_import_dialog.dart`, `lib/widgets/image_exam_import_dialog.dart`, `lib/widgets/image_subject_import_dialog.dart`, `lib/widgets/ai_exam_plan_dialog.dart`.
- **Excel / CSV Import:** `lib/services/timetable_import_service.dart` và `lib/widgets/timetable_import_dialog.dart` (xử lý cục bộ bằng thư viện `excel`/`csv`, không dùng AI).

## 3. Luồng AI Assistant hiện tại & Mục tiêu sau chuyển đổi
- **Hiện tại:** `AiAssistantScreen` → `ExamPilotAiAssistantService` (local NLU + `AiConversationMemory` + `SmartSchedulingEngine`) → Supabase Edge Function `analyze-timetable-image` (`feature: "ai_assistant"`) → OpenAI.
- **Sau chuyển đổi:** `AiAssistantScreen` → `ExamPilotAiAssistantService` (giữ nguyên local NLU, `AiConversationMemory`, `AiChatRepository` SQLite v15/WebStorage, `SmartSchedulingEngine`, `SmartTimetableSaveCoordinator`) → `OllamaChatProvider` → `http://192.168.1.11:11434/api/chat` (`qwen3:1.7b`).

## 4. Kế hoạch sửa / xóa / giữ nguyên
- **Tạo mới:** `lib/services/ai/ollama_config.dart`, `lib/services/ai/ollama_chat_provider.dart`, `android/app/src/main/res/xml/network_security_config.xml`, `test/ollama_qwen_migration_test.dart`.
- **Chỉnh sửa:** `android/app/src/main/AndroidManifest.xml`, `lib/services/ai/exam_pilot_ai_assistant_service.dart`, `lib/screens/ai_assistant_screen.dart` (hiển thị trạng thái kết nối Ollama), `supabase/functions/analyze-timetable-image/index.ts`, `supabase/functions/analyze-timetable-image/ai_assistant_config.ts`.
- **Xóa:** `supabase/functions/analyze-timetable-image/openai_provider.ts`, `test/openai_gpt_migration_test.dart`, `docs/openai_*.md`.
- **Giữ nguyên:** Toàn bộ luồng Gemini OCR, Excel import, SQLite v15 (`ai_conversations`, `ai_messages`), `AiChatRepository`, `SmartSchedulingEngine`, `SmartTimetableSaveCoordinator`.
