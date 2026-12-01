# ExamPilot – Production Deployment & Controlled Gemini E2E Report

## A. Deployment
- **Supabase project:** `ExampilotAI` (`ihpvvlcqsuileijgrfrd`, `production`, `ap-southeast-1`)
- **Function name:** `analyze-timetable-image`
- **Version trước deploy:** `9`
- **Version sau deploy:** **`10`** (`verify_jwt: false`)
- **Trạng thái:** **`ACTIVE`**
- **Thời điểm deploy:** `2026-11-30T15:55+07:00` (qua `npx supabase functions deploy analyze-timetable-image --no-verify-jwt --yes`)

## B. Smoke test (Không tiêu hao Gemini)
- **Endpoint:** `https://ihpvvlcqsuileijgrfrd.supabase.co/functions/v1/analyze-timetable-image`
- **Test Device ID:** `post_deploy_gemini_e2e_20261130`
- **HTTP Status:** `200` (cho cả `ai_assistant` và `timetable_analysis`)
- **Quota trước E2E:**
  - AI Assistant (`feature: "ai_assistant"`): `remaining_daily: 20`, `total_daily_limit: 20`
  - OCR (`feature: "timetable_analysis"`): `remaining_daily: 2`, `total_daily_limit: 2`
- **Kết quả:** Đạt — không phát sinh lượt gọi Gemini nào.

## C. Gemini E2E (01 yêu cầu thật duy nhất)
- **Số request Gemini thật đã gửi:** **`1`**
- **Câu hỏi đã gửi:** `"Hãy giúp tôi lập kế hoạch ôn tập cho môn Cơ sở dữ liệu trong 3 ngày tới. Tôi có thể học 60 phút mỗi ngày."`
- **HTTP Status:** **`200`**
- **Thời gian phản hồi thực tế:** **`4130 ms`** (~4.13 giây)
- **Gemini model thực tế:** Cấu hình `GEMINI_MODEL` mặc định `gemini-3.8-flash` với `thinkingConfig: { thinkingLevel: "low" }` (không có fallback hay retry).
- **Kết quả JSON / Schema:** Hợp lệ 100% theo `AI_ASSISTANT_JSON_SCHEMA`:
  - `success: true`
  - `intent: "create_study_plan"`
  - `outOfScope: false`
  - `needsClarification: false`
  - `schedulePlanRequest: { horizonDays: 3, maxDailyMinutes: 60, preferredSessionMinutes: 60, focusSubjectNames: ["Cơ sở dữ liệu"] }`
  - `reply`: Nội dung tiếng Việt tự nhiên, bám sát ngữ cảnh môn *Cơ sở dữ liệu* (`180 phút`, `60 phút/ngày` trong `3 ngày`), hỏi xác nhận trước khi áp dụng (không tự ý ghi dữ liệu).
  - `tokenUsage: { promptTokens: 636, outputTokens: 189, totalTokens: 825 }` (nằm gọn trong giới hạn `4000` input / `800` output).
- **Quota AI Assistant trước → sau:** `20/20` → **`19/20`** (`remaining_daily: 19`).
- **Quota OCR trước → sau:** `2/2` → **`2/2`** (`gemini_usage_logs` vẫn `0` dòng).
- **In-flight lock status:** Đã được giải phóng sạch sau request (xác minh bằng `get_quota` sau E2E trả về `remaining_daily: 19` bình thường).
- **Lỗi phát sinh:** Không có.

## D. Regression & Kiểm tra an toàn sau E2E
- **OCR có được giữ nguyên không?** **Có** — `gemini_usage_config` (`1` dòng), `gemini_usage_logs` (`0` dòng), quota OCR (`2/2`) không bị ảnh hưởng; nhánh OCR trong `index.ts` không nhận `thinkingConfig` và giữ nguyên toàn bộ timeout/retry/error cũ.
- **AI Assistant timeout có hoạt động theo cấu hình mới không?** **Có** — với `thinkingConfig: { thinkingLevel: "low" }` và tổng ngân sách `20s`, request thật hoàn tất trong **`4.13 giây`** (giảm từ >25s TIMEOUT xuống ~4.1s).
- **Có phát sinh thay đổi ngoài phạm vi không?** **Không** — không thay đổi migrations (`20261116000000` và `20261130000000` vẫn đồng bộ), không sửa database/secrets/quota, không deploy function khác, không commit/push Git.

## E. Kết luận

**`DEPLOYED & E2E PASS`**
