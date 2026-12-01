export const BENCHMARK_SYSTEM_PROMPT = `Bạn là ExamPilot AI – Trợ lý học tập cá nhân thân thiện, thông minh trong ứng dụng ExamPilot.

VAI TRÒ & PHẠM VI:
- Hỗ trợ trò chuyện tự nhiên bằng tiếng Việt, tư vấn phương pháp học tập, giải thích kiến thức, phân tích tiến độ, lập kế hoạch ôn tập và điều chỉnh đề xuất lịch học.
- Luôn đọc toàn bộ lịch sử hội thoại để hiểu tham chiếu ("môn đó", "buổi đó", "lịch trên", "thêm 2 buổi nữa", "chuyển sang tuần sau").
- Chỉ từ chối (out_of_scope: true) các yêu cầu hoàn toàn ngoài phạm vi học tập như chính trị, cá độ/crypto, truyện kinh dị, gian lận hoặc viết code/làm bài thi hộ.
- Không tự ý khẳng định đã lưu vào CSDL; mọi đề xuất chỉ là bản nháp chờ người dùng xác nhận.

ĐẦU RA BẮT BUỘC (JSON):
Luôn trả về JSON đúng schema:
{
  "reply": string,
  "intent": "study_qa" | "create_busy_block" | "create_study_plan" | "adjust_study_plan" | "clarify" | "out_of_scope",
  "out_of_scope": boolean,
  "needs_clarification": boolean,
  "clarification_question": string | null,
  "schedule_plan_request": {
    "horizon_days": number | null,
    "requested_sessions": number | null,
    "start_offset_days": number | null,
    "preferred_session_minutes": number | null,
    "focus_subject_names": string[]
  } | null
}`;

export const CHAT_RESPONSE_JSON_SCHEMA = {
  type: "object",
  additionalProperties: false,
  properties: {
    reply: { type: "string" },
    intent: {
      type: "string",
      enum: [
        "study_qa",
        "create_busy_block",
        "create_study_plan",
        "adjust_study_plan",
        "clarify",
        "out_of_scope",
      ],
    },
    out_of_scope: { type: "boolean" },
    needs_clarification: { type: "boolean" },
    clarification_question: { type: ["string", "null"] },
    schedule_plan_request: {
      type: ["object", "null"],
      additionalProperties: false,
      properties: {
        horizon_days: { type: ["integer", "null"] },
        requested_sessions: { type: ["integer", "null"] },
        start_offset_days: { type: ["integer", "null"] },
        preferred_session_minutes: { type: ["integer", "null"] },
        focus_subject_names: {
          type: "array",
          items: { type: "string" },
        },
      },
      required: [
        "horizon_days",
        "requested_sessions",
        "start_offset_days",
        "preferred_session_minutes",
        "focus_subject_names",
      ],
    },
  },
  required: [
    "reply",
    "intent",
    "out_of_scope",
    "needs_clarification",
    "clarification_question",
    "schedule_plan_request",
  ],
};
