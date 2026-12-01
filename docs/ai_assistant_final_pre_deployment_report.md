# ExamPilot – AI Assistant Final Pre-Deployment Review

**Ngày rà soát:** 2026-11-30  
**Phạm vi:** Rà soát cuối cùng nhánh AI Assistant trước khi deploy Edge Function lên Production (chưa deploy, chưa gọi Gemini Production).

---

## 1. Kiểm tra HTTP Status (`INVALID_RESPONSE`)
- **Đã phát hiện & sửa trong `supabase/functions/analyze-timetable-image/index.ts`:**
  - Trước rà soát, khi `isAiAssistant === true` gặp `MAX_TOKENS`, `candidateText` rỗng hoặc `JSON.parse` thất bại, Edge Function vẫn trả `HTTP 200`.
  - Đã cập nhật cả 3 điểm trả `INVALID_RESPONSE` của `isAiAssistant` sang **`HTTP 502`** (`{ status: isAiAssistant ? 502 : 200 }`), giữ nguyên `errorCode: "INVALID_RESPONSE"` và giữ nguyên `HTTP 200` cho nhánh OCR (`!isAiAssistant`).
- **Flutter client (`ExamPilotAiAssistantService`):**
  - `_mapRemoteErrorMessage` xử lý `INVALID_RESPONSE` (`HTTP 502`) bằng thông báo thân thiện tiếng Việt và đánh dấu `isError: true`.
  - Đã bổ sung unit test xác minh `HTTP 502 INVALID_RESPONSE` trong `test/flexible_scheduling_and_ai_assistant_test.dart`.

## 2. Kiểm tra Tổng Deadline (Total Request Budget)
- `const aiDeadlineAt = startTime + AI_ASSISTANT_LIMITS.totalTimeoutMs` (`20000ms`) được khởi tạo **một lần duy nhất** trước vòng lặp `candidateModels`.
- Mỗi lần `fetch` của AI Assistant sử dụng `timeoutMs = Math.max(1, aiDeadlineAt - Date.now())` (dùng chung ngân sách 20s, không cộng dồn 20s + 20s).
- Trước khi thử `candidateModels[1]` (`i > 0`), kiểm tra `remainingBudgetMs < AI_ASSISTANT_LIMITS.minFallbackBudgetMs` (`6000ms`); nếu không đủ 6s thì bỏ qua fallback.
- Flutter client đặt `AiAssistantConfig.requestTimeout = Duration(seconds: 30)`, lớn hơn tổng thời gian tối đa `20s` phía server để nhận phản hồi lỗi có cấu trúc từ Edge Function thay vì tự ngắt sớm.

## 3. Kiểm tra Fallback & Retry
- `maxRetriesPerModel = 0` cho `isAiAssistant` (không tự retry trên cùng model, không tạo request trùng).
- Trong `catch (fetchErr)` của `isAiAssistant`: ném lỗi ngay lập tức khi `AbortError` hoặc lỗi kết nối, **không** fallback sang model khác.
- Với lỗi HTTP từ Gemini: không fallback với `400`, `404` (`INVALID_MODEL`) hay `429` (`RATE_LIMITED`). Chỉ fallback sang `candidateModels[1]` khi `lastStatusCode === 503` **và** thời gian còn lại `>= 6000ms`.

## 4. Kiểm tra Bảo toàn OCR (`git diff`)
Đối chiếu `git diff supabase/functions/analyze-timetable-image/index.ts` xác nhận nhánh OCR (`!isAiAssistant`):
- Không nhận `thinkingConfig` (`...(isAiAssistant ? { thinkingConfig: AI_ASSISTANT_THINKING_CONFIG } : {})`).
- Giữ nguyên timeout `25000ms`, `maxRetriesPerModel = 1`, `maxOutputTokens = 2048`.
- Giữ nguyên `candidateModels`, quota RPC (`check_and_acquire_gemini_quota`, `release_gemini_quota`, `get_device_gemini_quota`), error codes và thông báo lỗi OCR.

## 5. Kết quả kiểm tra cuối
- **`dart analyze lib test/flexible_scheduling_and_ai_assistant_test.dart`:** **0 errors, 0 warnings** (6 `info` lint).
- **`flutter test test/flexible_scheduling_and_ai_assistant_test.dart`:** **22/22 tests passed** (bao gồm test mới cho `HTTP 502 INVALID_RESPONSE`).
- **`flutter test test/phase6d_ai_timetable_test.dart test/phase7b_1_ai_exam_and_subject_import_test.dart test/phase7c_ai_study_plan_test.dart`:** **52/52 tests passed** (OCR và các tính năng AI cũ không bị regression).
- **`git status -s`:** Chỉ các file thuộc phạm vi G9.0, Flexible Scheduling, AI Assistant và báo cáo; chưa deploy, chưa sửa DB/migrations/secrets, chưa build APK và chưa commit/push Git.

## 6. Kết luận

**`READY TO DEPLOY`**

Edge Function `analyze-timetable-image` và Flutter client đã sẵn sàng để deploy lên Production khi bạn cho phép (`npx supabase functions deploy analyze-timetable-image --no-verify-jwt`), sau đó thực hiện 1 live smoke test xác nhận Gemini phản hồi thành công.
