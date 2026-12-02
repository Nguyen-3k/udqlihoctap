# EXAMPILOT – AI ASSISTANT CONTINUITY & MEMORY UPGRADE REPORT

**Workspace:** `D:\Flutter PJ\exampilot` (branch `main`)  
**Thời điểm hoàn thành:** 2026-12-02  
**Trạng thái tổng thể:** **PASS** (các hạng mục cốt lõi hoạt động ổn định, `dart analyze lib test` 0 errors/0 warnings, toàn bộ test liên quan PASS)

---

## 1. Các file đã sửa và tạo mới

### Tạo mới
1. `lib/repositories/ai_chat_repository.dart`: Repository lưu trữ bền vững cuộc hội thoại (`AiConversation`), danh sách tin nhắn (`AiChatMessage`), bộ nhớ ngữ cảnh (`AiConversationMemory`), bản tóm tắt (`summary`) và đề xuất đang chờ xác nhận (`SmartTimetableProposal` / `AiBusyBlockDraft`) trên SQLite (Android) và `WebAiChatStorage` (Web / Test fallback).
2. `test/ai_assistant_continuity_test.dart`: Bộ kiểm thử tích hợp cho nâng cấp Continuity & Memory (SQLite v14→v15 migration, khôi phục tin nhắn & pending proposal khi đóng/mở lại `AiAssistantScreen`, bộ nhớ >10 lượt, tham chiếu `"môn đó"` / `"nó"`, thêm buổi, chuyển tuần sau, hỏi lại khi mơ hồ, WebStorage).

### Chỉnh sửa
1. `lib/models/smart_timetable_proposal.dart`: Bổ sung `toJson()` và `fromJson()` cho `ProposedStudySession`, `UnscheduledTaskItem` và `SmartTimetableProposal`.
2. `lib/models/ai_assistant_models.dart`:
   - Bổ sung `toPayloadJson()`, `toJson()`, `fromJson()` cho `AiBusyBlockDraft` và `AiChatMessage`.
   - Thêm `AiConversationMemory` (lưu `activeSubjectId`, `activeSubjectName`, `activeTaskIds`, `goal`, `preferredPeriod`, `avoidedPeriods`, `hasPendingProposal`, `updatedAt`) và `AiConversation`.
3. `lib/database/database_helper.dart`: Nâng `databaseVersion` từ `14` lên `15`; thêm `createAiAssistantTables` tạo 2 bảng `ai_conversations` và `ai_messages` (kèm index `idx_ai_messages_conv_order` và `ON DELETE CASCADE`) trong cả `_onCreate` và `_onUpgrade` (`oldVersion < 15`).
4. `lib/services/web_storage_stub.dart` & `lib/services/web_storage_web.dart`: Thêm `WebAiChatStorage` lưu danh sách hội thoại dạng JSON trong `window.localStorage` (`exampilot_web_ai_conversations`) trên Web và in-memory trên môi trường non-web/test.
5. `lib/services/ai/ai_scope_and_token_guard.dart`: Cập nhật `trimAndSummarizeHistory` nhận thêm `conversationSummary` và `memorySummary` để giữ ngữ cảnh khi lịch sử vượt quá cửa sổ gần nhất (`recentTurnsToKeep = 10`) mà vẫn nằm trong giới hạn token.
6. `lib/services/ai/exam_pilot_ai_assistant_service.dart`:
   - Bổ sung tham số tùy chọn `memory` và `conversationSummary` cho `sendMessage(...)`, `_tryHandleStudyPlanIntent(...)`, `_tryHandleLocalQa(...)` và `_callRemoteAssistant(...)`.
   - Thêm `extractMemoryFromConversation(...)` (duyệt theo thứ tự thời gian để thông tin mới ghi đè thông tin cũ) và `buildCompactConversationSummary(...)`.
   - Mở rộng nhận diện tham chiếu ngữ cảnh (`"môn đó"`, `"môn này"`, `"buổi đó"`, `"nó"`), fallback về `AiConversationMemory` khi lịch sử đã bị cắt ngắn, và trả lời làm rõ (`AiAssistantIntent.clarify`) khi thiếu căn cứ xác định đối tượng.
   - Rõ ràng hơn trong thông báo đề xuất: ghi rõ đây là **đề xuất (chưa lưu vào lịch)** cho đến khi người dùng bấm xác nhận.
7. `lib/screens/ai_assistant_screen.dart`:
   - Tự động tải cuộc hội thoại gần nhất trong `initState()` qua `AiChatRepository.loadOrCreateLatestConversation()` (không tạo hội thoại trùng mỗi lần mở).
   - Lưu bền vững ngay sau mỗi lần gửi tin, nhận phản hồi, sửa/xóa buổi trong proposal, tạo lại đề xuất, xác nhận lưu hoặc hủy đề xuất.
   - Bổ sung nút **Cuộc hội thoại mới** (`Icons.add_comment_outlined`) chỉ tạo hội thoại mới khi người dùng chủ động chọn, bên cạnh nút **Xóa đoạn chat**.
8. `test/flexible_scheduling_and_ai_assistant_test.dart`: Gọi `WebAiChatStorage.clear()` trong `setUp` để cô lập trạng thái giữa các `testWidgets`.

---

## 2. Cơ chế lưu lịch sử hội thoại & khôi phục pending proposal

- **Android (SQLite v15):**
  - Bảng `ai_conversations` lưu `id`, `title`, `summary`, `context_json` (`AiConversationMemory`), `created_at`, `updated_at`.
  - Bảng `ai_messages` lưu `id`, `conversation_id`, `role`, `content`, `created_at`, `payload_json` (chứa `intent`, `proposal`, `busyBlockDraft`, `isConfirmed`, `isCancelled`, `pendingSubjectDraft`, `pendingTaskDraft`, `suggestedReplies`, `pendingClarification*`), `sort_order`.
  - Toàn bộ thao tác ghi trong `AiChatRepository.saveConversation` chạy trong **1 SQLite transaction**.
- **Web (Offline-first / `localStorage`):** `WebAiChatStorage` lưu và đọc danh sách `AiConversation` từ `window.localStorage` dưới khóa `exampilot_web_ai_conversations`.
- **Khôi phục khi mở lại màn hình / ứng dụng:** `AiAssistantScreen` nạp cuộc hội thoại gần nhất (`ORDER BY updated_at DESC LIMIT 1`), khôi phục toàn bộ `_messages` theo đúng thứ tự kèm trạng thái `isConfirmed` / `isCancelled` của `SmartTimetableProposal` và `AiBusyBlockDraft`. Dữ liệu lịch học vẫn **chỉ được lưu vào Core DB** khi người dùng bấm **Xác nhận lưu lịch** qua `SmartTimetableSaveCoordinator`.

---

## 3. Cơ chế quản lý Conversation Context & Memory

- Sau mỗi lượt hội thoại, `ExamPilotAiAssistantService.extractMemoryFromConversation` cập nhật `AiConversationMemory` theo thứ tự thời gian (thông tin mới ghi đè thông tin cũ): môn học đang trao đổi, mục tiêu, khung giờ ưu tiên (`morning` / `afternoon` / `evening`), khung giờ tránh và trạng thái đề xuất đang chờ.
- Khi lịch sử dài hơn `recentTurnsToKeep` (`10`), `buildCompactConversationSummary` và `AiScopeAndTokenGuard.trimAndSummarizeHistory` kết hợp `AiConversationMemory.toPromptSummary()` với bản tóm tắt các lượt cũ và tối đa 10 lượt gần nhất, giữ payload dưới `maxInputTokens` (`5000`).
- Các tham chiếu như `"môn đó"`, `"nó"`, `"buổi đó"` ưu tiên tra cứu từ lịch sử gần nhất, sau đó fallback sang `AiConversationMemory`; nếu cả hai đều trống thì AI chủ động hỏi lại (`AiAssistantIntent.clarify`) thay vì tự đoán.

---

## 4. Migration SQLite

- **Phiên bản:** `14` → `15` (`DatabaseHelper.databaseVersion = 15`).
- **Nâng cấp an toàn (`_onUpgrade` với `oldVersion < 15`):** Chỉ tạo mới 2 bảng `ai_conversations` và `ai_messages` bằng `CREATE TABLE IF NOT EXISTS`, không sửa hoặc xóa bất kỳ bảng dữ liệu học tập hiện có nào.

---

## 5. Kết quả kiểm thử thực tế

| Kiểm tra | Phạm vi | Kết quả |
|---|---|---|
| `dart analyze lib test` | Toàn bộ `lib/` và `test/` | **PASS** (0 errors, 0 warnings; 9 `info` lints) |
| `flutter test test/ai_assistant_continuity_test.dart` | SQLite v14→v15 migration, khôi phục tin nhắn & pending proposal khi thoát/mở lại `AiAssistantScreen`, bộ nhớ >10 lượt, tham chiếu `"môn đó"`/`"nó"`, thêm buổi, chuyển tuần sau, WebStorage, xác nhận lưu qua `SmartTimetableSaveCoordinator` | **PASS** (3/3 tests) |
| `flutter test test/flexible_scheduling_and_ai_assistant_test.dart` | Toàn bộ bộ test AI Assistant hiện có (9A–9I) | **PASS** (48/48 tests) |
| `flutter test test/g9_0_1_data_foundation_test.dart` | Schema foundation & WebStorage CRUD | **PASS** |

---

## 6. Hạng mục chưa thực hiện / Lưu ý

- **Không** deploy Supabase Production, **không** chạy benchmark API hàng loạt, **không** commit/push Git và **không** xuất APK theo đúng giới hạn của yêu cầu.
- Các bài kiểm thử trên sử dụng `sqflite_common_ffi` và `WebAiChatStorage` (in-memory stub) trên Windows; nếu cần kiểm tra trực quan trên thiết bị Android thật trước buổi trình diễn, có thể chạy `flutter run` trực tiếp trên máy ảo/thiết bị.
