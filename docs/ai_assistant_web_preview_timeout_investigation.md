# Bug Investigation – AI Assistant Timeout in Flutter Web Preview

**Ngày điều tra:** 2026-11-30  
**Câu hỏi gây lỗi trên Web Preview (`localhost:56671`):**  
`"tôi đang học môn kĩ thuật lập trình và chiều 2/12 tôi cần ôn môn đó"`  
**Thông báo lỗi người dùng nhận được:**  
`"Trợ lý AI phản hồi quá thời gian chờ. Vui lòng thử lại với câu hỏi ngắn gọn hơn."`

---

## 1. Xác định tầng thất bại trong luồng request

Đối chiếu chính xác thông báo lỗi nhận được trên UI với mã nguồn:
- Client timeout (`TimeoutException` 30s trong `ExamPilotAiAssistantService`) trả: `"Kết nối tới máy chủ AI quá thời gian chờ (30s)..."`.
- Server timeout (`HTTP 504`, `errorCode: "TIMEOUT"`, `AbortError` sau 20s trong `supabase/functions/analyze-timetable-image/index.ts` dòng 782) trả **đúng nguyên văn**:  
  `"Trợ lý AI phản hồi quá thời gian chờ. Vui lòng thử lại với câu hỏi ngắn gọn hơn."`

**Kết luận luồng request:**
1. Flutter Web **đã gọi đúng** Supabase Edge Function Production (`https://ihpvvlcqsuileijgrfrd.supabase.co/functions/v1/analyze-timetable-image` v10).
2. **Không bị chặn CORS** (nếu bị CORS, `http.Client` sẽ ném `ClientException` và UI sẽ hiển thị thông báo mất mạng, không thể nhận được chuỗi 504 từ Edge Function).
3. **Flutter client không tự timeout sớm** (đã đợi đủ và nhận phản hồi HTTP `504` có cấu trúc từ Edge Function sau ngân sách 20 giây của server).
4. **Nguyên nhân lỗi xảy ra ở 2 điểm kết hợp:**
   - **Điểm 1 (Local NLU bỏ sót):** `_tryHandleStudyPlanIntent` không nhận diện cụm `"cần ôn"`, `"cần học"`, `"ôn môn"`, không chuẩn hóa biến thể dấu tiếng Việt (`kĩ` vs `kỹ`), không trích xuất ngày tường minh `"2/12"` để tính `horizonDays` và không kiểm tra môn chưa tồn tại cục bộ — khiến câu hỏi này bị đẩy không cần thiết lên Gemini Production.
   - **Điểm 2 (Upstream Gemini > 20s):** Khi request bị đẩy lên Gemini, phản hồi upstream cho prompt này vượt quá ngân sách `20s` của Edge Function nên Edge Function ngắt an toàn bằng `HTTP 504 TIMEOUT`.

---

## 2. Bản sửa đã thực hiện (Local NLU, không sửa Backend/Production)

- **File thay đổi:** `lib/services/ai/exam_pilot_ai_assistant_service.dart`
  1. Bổ sung từ khóa `'cần ôn'`, `'cần học'`, `'ôn môn'` vào `_tryHandleStudyPlanIntent`.
  2. Bổ sung `_normalizeVietnameseVariants` chuẩn hóa `kĩ/kỹ`, `kì/kỳ`, `lí/lý`, `mĩ/mỹ`, `tĩ/tỹ`, `hoá/hóa`, `oà/òa` trong `_findMentionedSubject`.
  3. Bổ sung `_tryParseExplicitDate` để parse ngày `dd/MM` (ví dụ `2/12` → `2026-12-02`) và tính `horizonDays` bao phủ ngày đó; nhận diện khung `"chiều 2/12"` / `"sáng 2/12"` / `"tối 2/12"` dựa trên `StudyAvailabilityConfig` (nếu khung đó đang tắt thì thông báo rõ, không tự ý xếp ngoài giờ cấu hình).
  4. Bổ sung `_extractExplicitSubjectPhrase`: nếu người dùng nêu tên môn (ví dụ `"môn kĩ thuật lập trình"`) nhưng môn đó chưa có trong `data.subjects`, trả lời ngay tại local hướng dẫn thêm môn/công việc vào ExamPilot trước — **0 lượt gọi Gemini**, **0 proposal giả**, **0 ghi DB**.

---

## 3. Kết quả kiểm thử sau sửa

- **`dart analyze lib test`:** **0 errors, 0 warnings** (chỉ còn 6 `info` lint cũ).
- **`flutter test test/flexible_scheduling_and_ai_assistant_test.dart`:** **27/27 PASSED**, bao gồm test mới cho đúng câu `"tôi đang học môn kĩ thuật lập trình và chiều 2/12 tôi cần ôn môn đó"`:
  - Khi có môn `"Kỹ thuật lập trình"`: Local NLU xử lý với **0 lượt gọi Gemini**, tạo `SmartTimetableProposal` đúng môn `sub_ktlp` trong khung buổi chiều (`13:00–17:30`).
  - Khi chưa có môn đó: Local NLU xử lý với **0 lượt gọi Gemini**, không tạo proposal giả, nhắc thêm môn/công việc.
- **`flutter test test/g9_0_3_smart_timetable_ui_test.dart`:** **7/7 PASSED** (tất cả luồng UI Smart Timetable, SaveCoordinator chống trùng, chặn lịch nền đổi và rollback transaction đều đạt).
- **`flutter test test/g9_0_4_study_timer_integration_test.dart`:** **5/5 PASSED** (chạy độc lập).
- Không thay đổi Edge Function, Gemini model, quota, database, migrations; không deploy, không commit/push Git và không build APK.

---

## 4. Kết luận

**`ROOT CAUSE CONFIRMED & FIXED`**

Xác nhận cuối đối với câu `"Tôi đang học môn kĩ thuật lập trình và chiều 2/12 tôi cần ôn môn đó."`:
- Ngày `2/12` được phân giải theo năm hiện tại (`2026-12-02`, `horizonDays` tự tính từ ngày hiện tại).
- Khung buổi chiều lấy từ `StudyAvailabilityConfig.afternoon` (`13:00–17:30`); nếu tắt sẽ thông báo rõ, không tự suy đoán giờ khác.
- Cả 2 trường hợp (môn đã có và chưa có trong danh mục) đều xử lý tại Local NLU với **0 lượt gọi Gemini**, **0 proposal giả** và **0 tự ý lưu lịch**.
