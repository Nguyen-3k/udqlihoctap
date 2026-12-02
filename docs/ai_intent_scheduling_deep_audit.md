# EXAMPILOT – DEEP AUDIT AI MODEL, INTENT UNDERSTANDING & SMART SCHEDULING

**Workspace:** `D:\Flutter PJ\exampilot` (branch `main`)  
**Thời điểm hoàn thành:** 2026-12-02  
**Trạng thái:** **PASS** (đã xác minh model, tìm đúng nguyên nhân gốc, sửa NLU/Memory/Scheduler integration và pass toàn bộ test)

---

## 1. Model ID thực tế xác minh được & Nguồn xác minh

| Tầng | Thành phần | Giá trị xác minh từ source code | Nguồn |
|---|---|---|---|
| **Flutter Client** | Service gọi AI | `ExamPilotAiAssistantService` → `SupabaseConfig.analyzeTimetableFunctionUrl` (`https://ihpvvlcqsuileijgrfrd.supabase.co/functions/v1/analyze-timetable-image`, `feature: "ai_assistant"`) | `lib/services/ai/exam_pilot_ai_assistant_service.dart`, `lib/config/supabase_config.dart` |
| **Edge Function (Local)** | Model chính (`configuredModel`) | `(Deno.env.get("GEMINI_MODEL") \|\| "gemini-3.8-flash").trim()` gọi qua endpoint Gemini `v1beta` (`:generateContent`) | `supabase/functions/analyze-timetable-image/index.ts:162-163, 497` |
| **Edge Function (Local)** | Model fallback | `"gemini-3-flash-preview"` (nếu `configuredModel` khác `"gemini-3-flash-preview"` và còn `>= 6000ms` budget) | `supabase/functions/analyze-timetable-image/index.ts:402-405, 488` |
| **GPT / Provider khác** | Trong ứng dụng Flutter & Edge Function | **Không có** GPT/OpenAI provider nào trong `lib/` hoặc `supabase/` (`tools/ai-benchmark/` là bộ benchmark độc lập, chưa tích hợp vào app) | Kiểm tra toàn bộ `lib/` và `supabase/` |
| **Supabase Production** | Phiên bản đang deploy | Production chạy **version 10** (giá trị biến môi trường `GEMINI_MODEL` trong Supabase Secrets không thể đọc trực tiếp từ workspace cục bộ nếu không truy cập Dashboard/CLI Secrets) | Handoff context & `index.ts` |

---

## 2. Sơ đồ luồng AI từ Flutter đến SmartSchedulingEngine

```mermaid
flowchart TD
  U["Người dùng nhập câu lệnh"] --> S["AiAssistantScreen._sendText"]
  S --> G["ExamPilotAiAssistantService.sendMessage"]
  G --> OOS{"Out-of-scope?"}
  OOS -- "Có" --> R0["Từ chối lịch sự (0 API)"]
  OOS -- "Không" --> B{"Busy Block Intent?"}
  B -- "Có ngày/giờ bận cụ thể" --> R1["PersonalTimeBlock Draft"]
  B -- "Ưu tiên khung giờ chung (không ngày/giờ)" --> P
  B -- "Không" --> P{"_tryHandleStudyPlanIntent"}
  P -- "Match ý định lịch/thời gian" --> PR["Trích xuất _extractPeriodPreferences + AiConversationMemory"]
  PR --> LP{"Có pending proposal & đang sửa?"}
  LP -- "Có (thêm buổi / dời tuần / chuyển sang tối-sáng-chiều / tăng giờ)" --> E1["_tryEditLiveProposal -> SmartSchedulingEngine"]
  LP -- "Không (hoặc đổi sang môn mới)" --> E2["buildRegeneratedProposalMessage -> SmartSchedulingEngine"]
  P -- "Không" --> QA{"_tryHandleLocalQa"}
  QA -- "Match" --> R2["Trả lời dữ liệu cục bộ (0 API)"]
  QA -- "Không" --> REM["_callRemoteAssistant -> Edge Function analyze-timetable-image"]
  REM --> SPR{"Có schedulePlanRequest?"}
  SPR -- "Có" --> E3["_applyPeriodConstraints(memory) -> SmartSchedulingEngine"]
  E1 --> UI["Hiển thị AiProposalCard (chưa lưu DB, chờ xác nhận)"]
  E2 --> UI
  E3 --> UI
```

---

## 3. Nguyên nhân chính xác khiến yêu cầu học buổi tối bị bỏ qua

1. **`"tôi muốn học tối"` không khớp bộ nhận diện khung buổi tối cũ:**
   - Câu `"tôi muốn học tối"` (`norm = "toi muon hoc toi"`) khớp `isPlanIntent` qua `'muon hoc'`, nhưng khối `wantsEvening` cũ chỉ kiểm tra `'vao buoi toi'`, `'sang toi'`, `'toi nay'`, `'chi ranh'`/`'thuong ranh'`, hoặc `'toi dd/MM'`.
   - Do `wantsEvening == false`, `availability` giữ nguyên mặc định (Sáng 06:00–11:30, Chiều 13:00–17:30, Tối 18:30–22:30 đều bật), nên `SmartSchedulingEngine` xếp vào các slot sớm nhất trước deadline 14:28 (`10:35–11:05`, `13:00–13:30`, `13:45–14:30`).
2. **Các biến thể tự nhiên khác cũng bị sót hoặc bị chặn nhầm:**
   - `"Tôi không học được buổi sáng."` bị `_tryHandleBusyBlockIntent` bắt nhầm vì có cụm `'không học được'` (dù không có ngày/giờ cụ thể), thay vì đi vào `_tryHandleStudyPlanIntent` để tắt khung buổi sáng.
   - `"Tuần sau tôi rảnh buổi tối."` không khớp `wantsEvening` cũ.
   - `"Chuyển các buổi này sang tối."` chưa có nhánh xử lý `isMovePeriod` trong `_tryEditLiveProposal`.
3. **Mất `preferredPeriod` khi đi qua Remote `schedulePlanRequest`:**
   - Nhánh `schedulePlanRequest` trong `_callRemoteAssistant` trước đó dùng trực tiếp `data.studyAvailability` mà không áp dụng `memory?.preferredPeriod` và `memory?.avoidedPeriods`.
4. **Thông báo xung đột deadline chưa rõ ràng:**
   - Khi người dùng chỉ rảnh buổi tối (`>= 18:30`) mà deadline là `02/12 14:28`, `SmartSchedulingEngine` bảo toàn đúng deadline (trả `proposedSessions: []` + `unscheduledTasks`), nhưng `buildRegeneratedProposalMessage` chỉ trả câu chung chung `"Không tìm được khung giờ trống phù hợp..."` mà không nêu rõ hạn chót `14:28` và các lựa chọn cho người dùng.

---

## 4. Các file đã sửa & tạo mới

1. `lib/services/ai/exam_pilot_ai_assistant_service.dart`:
   - Tạo helper dùng chung `_extractPeriodPreferences(String norm)` và `_applyPeriodConstraints(...)` (tách biệt rõ `tránh/không học được buổi ...` khỏi `học tối / buổi tối / sang tối` và không bắt nhầm `"sang tuần sau"` thành `"buổi sáng"`).
   - Bỏ qua `_tryHandleBusyBlockIntent` khi câu nói chỉ là sở thích tránh khung giờ chung (không có ngày/giờ cụ thể).
   - Bổ sung `isMovePeriod` trong `_tryEditLiveProposal` (kèm guard `isSwitchingSubject` để không chặn khi người dùng đổi sang môn học khác).
   - Áp dụng `_applyPeriodConstraints` từ `AiConversationMemory` cho cả nhánh `schedulePlanRequest` từ Remote AI.
   - Cải thiện `buildRegeneratedProposalMessage` và hỗ trợ câu hỏi `"Nếu không kịp deadline thì báo tôi."`: giải thích rõ task + deadline xung đột, khẳng định **không tự ý thay đổi deadline**, và gợi ý gia hạn deadline hoặc mở thêm khung giờ.
2. `test/ai_intent_scheduling_deep_audit_test.dart` (tạo mới): Kiểm thử toàn bộ Phần 2 (6 câu mẫu), Phần 3 (deadline `02/12 14:28` + `schedulePlanRequest` giữ `evening`) và Phần 4 (hội thoại 4 lượt `Toán cao cấp`).

---

## 5. Kết quả kiểm thử từng tình huống

| Bộ test | Phạm vi | Kết quả |
|---|---|---|
| `dart analyze lib test` | Toàn bộ `lib/` và `test/` | **PASS** (0 errors, 0 warnings; 9 `info` lints) |
| `test/ai_intent_scheduling_deep_audit_test.dart` | Phần 2 (6 câu time preference), Phần 3 (deadline `02/12 14:28` + remote `schedulePlanRequest`), Phần 4 (4 lượt `Toán cao cấp`) | **PASS (3/3)** |
| `test/flexible_scheduling_and_ai_assistant_test.dart` | Toàn bộ nhóm 9A–9I (bao gồm `9G.4`, `9H.1`, `9I.3`, `9E`) | **PASS (48/48)** |

---

## 6. Những gì chưa thể xác minh trên Production
- Giá trị thực tế của biến môi trường `GEMINI_MODEL` trên Supabase Secrets của project `ExampilotAI` (`ihpvvlcqsuileijgrfrd`) và nội dung code đã deploy ở Edge Function **version 10** chưa thể kiểm tra trực tiếp do giới hạn không truy cập/deploy Supabase Production trong nhiệm vụ này.
