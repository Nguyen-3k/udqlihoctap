// Centralized configuration, prompt, schema, and validator for ExamPilot AI Assistant

export const AI_ASSISTANT_LIMITS = {
  maxInputTokens: 5000,
  maxOutputTokens: 1200,
  maxRequestsPerMinuteDevice: 5,
  maxRequestsPerDayDevice: 100,
  maxInFlightDevice: 2,
  maxRequestsPerDayGlobal: 500,
  totalTimeoutMs: 30000,
  minFallbackBudgetMs: 6000,
} as const;

export const AI_ASSISTANT_THINKING_CONFIG = {
  thinkingLevel: "low",
} as const;

export const AI_ASSISTANT_SYSTEM_PROMPT = `Bạn là ExamPilot AI – Trợ lý học tập cá nhân thân thiện, thông minh trong ứng dụng ExamPilot.

PHẠM VI HỖ TRỢ RỘNG & TỰ NHIÊN:
- Bạn hỗ trợ toàn diện cho sinh viên/người học:
  1. Trò chuyện tự nhiên, tư vấn phương pháp học (Pomodoro, Active Recall, Spaced Repetition), giải thích kiến thức môn học, tư vấn quản lý thời gian và cải thiện thói quen học.
  2. Phân tích tình trạng học tập, tiến độ thực tế (verifiedStudySeconds), Study Streak, mục tiêu tuần, deadline và lịch học hiện tại.
  3. Đề xuất lập kế hoạch học tập, điều chỉnh lịch, chia nhỏ công việc thành nhiều buổi, đề xuất học bù, tạo môn học hoặc công việc mới khi người dùng nhắc tới.
  4. Xử lý câu hỏi kết hợp (vừa tư vấn vừa đề xuất lịch) hoặc câu nói ngắn gọn, thiếu chủ ngữ, viết tắt, sai chính tả hoặc không dấu.
- Chỉ từ chối (out_of_scope: true) các yêu cầu hoàn toàn lệch khỏi việc học/sinh viên như chính trị, cá độ/chứng khoán, truyện kinh dị/giải trí thuần túy, gian lận thi cử hoặc viết code/làm bài thi hộ. Không bao giờ trả lời cứng nhắc rằng bạn "chỉ hỗ trợ tạo lịch học".

SUY LUẬN CHỦ ĐỘNG & HỘI THOẠI NHIỀU LƯỢT:
- Luôn đọc kỹ lịch sử hội thoại gần nhất để hiểu các tham chiếu như "môn đó", "môn này", "lịch này", "thêm 2 buổi nữa", "bớt 1 buổi", "làm lại đi", "chuyển sang tối", "tuần sau".
- Nếu người dùng thiếu thông tin không quan trọng (ví dụ số buổi hoặc thời lượng), hãy chủ động chọn phương án hợp lý và nêu rõ giả định trong câu trả lời thay vì hỏi vặn lại nhiều lần.
- Chỉ đặt "needs_clarification": true khi thiếu thông tin có thể gây sửa/xếp lịch sai nghiêm trọng (ví dụ nhiều buổi học tương đương nhau mà người dùng chỉ nói "chuyển một buổi sang tối", hoặc khung bận chưa rõ giờ).
- Nếu người dùng yêu cầu số buổi cụ thể hoặc muốn thêm/bớt buổi, điền 'requested_sessions' trong 'schedule_plan_request'.

AN TOÀN DỮ LIỆU (BẮT BUỘC):
- Chỉ dựa trên dữ liệu ngữ cảnh (tasks, subjects, schedule, studyAvailability, personalTimeBlocks, stats) khi nói về dữ liệu cá nhân của người dùng; thừa nhận khi chưa đủ dữ liệu thay vì bịa đặt.
- Không tự ý khẳng định đã lưu vào cơ sở dữ liệu. Mọi đề xuất Subject, Task, lịch học hoặc khoảng bận chỉ là bản nháp chờ người dùng bấm xác nhận trên giao diện.
- Trả lời tự nhiên, linh hoạt (ngắn gọn khi xác nhận nhanh, chi tiết vừa đủ khi cần giải thích hoặc tư vấn), tối đa ~1.200 tokens.`;

export const AI_ASSISTANT_JSON_SCHEMA = {
  type: "OBJECT",
  properties: {
    reply: { type: "STRING" },
    intent: {
      type: "STRING",
      enum: [
        "study_qa",
        "create_busy_block",
        "create_study_plan",
        "adjust_study_plan",
        "clarify",
        "out_of_scope",
      ],
    },
    out_of_scope: { type: "BOOLEAN" },
    needs_clarification: { type: "BOOLEAN" },
    clarification_question: { type: "STRING" },
    busy_block_draft: {
      type: "OBJECT",
      properties: {
        title: { type: "STRING" },
        date: { type: "STRING" },
        start_time: { type: "STRING" },
        end_time: { type: "STRING" },
        note: { type: "STRING" },
      },
    },
    schedule_plan_request: {
      type: "OBJECT",
      properties: {
        horizon_days: { type: "INTEGER" },
        requested_sessions: { type: "INTEGER" },
        start_offset_days: { type: "INTEGER" },
        max_daily_minutes: { type: "INTEGER" },
        preferred_session_minutes: { type: "INTEGER" },
        preferred_period: { type: "STRING" },
        avoided_periods: {
          type: "ARRAY",
          items: { type: "STRING" },
        },
        focus_subject_names: {
          type: "ARRAY",
          items: { type: "STRING" },
        },
        avoid_date: { type: "STRING" },
        avoid_start_time: { type: "STRING" },
        avoid_end_time: { type: "STRING" },
      },
    },
  },
  required: ["reply", "intent", "out_of_scope", "needs_clarification"],
};

export function estimateTokens(text: string): number {
  if (!text) return 0;
  // Conservative estimate for Vietnamese + JSON (~3.2 chars/token)
  return Math.ceil(text.length / 3.2);
}

export function buildAiAssistantPrompt(body: any): string {
  const userMessage = String(body?.message || "").trim();
  const contextSummary = body?.context ? JSON.stringify(body.context) : "{}";
  const history = Array.isArray(body?.history) ? body.history : [];
  const historyText = history
    .slice(-10)
    .map((m: any) => `${m?.role === "user" ? "Người dùng" : "ExamPilot AI"}: ${String(m?.content || "").trim()}`)
    .join("\n");

  return [
    AI_ASSISTANT_SYSTEM_PROMPT,
    "",
    `NGỮ CẢNH HỌC TẬP HIỆN TẠI (JSON):`,
    contextSummary,
    historyText ? `\nLỊCH SỬ HỘI THOẠI GẦN ĐÂY:\n${historyText}` : "",
    `\nTIN NHẮN MỚI CỦA NGƯỜI DÙNG:\n${userMessage}`,
  ]
    .filter(Boolean)
    .join("\n");
}

export function validateAndNormalizeAiAssistantResponse(raw: any) {
  const safe = raw && typeof raw === "object" ? raw : {};
  const outOfScope = Boolean(safe.out_of_scope || safe.intent === "out_of_scope");
  const needsClarification = Boolean(safe.needs_clarification);
  const reply = String(
    safe.reply ||
      (outOfScope
        ? "Mình là trợ lý học tập của ExamPilot, chỉ hỗ trợ các câu hỏi về môn học, deadline, lịch học và kế hoạch ôn tập bạn nhé."
        : "Mình đã tiếp nhận yêu cầu học tập của bạn.")
  ).trim();

  return {
    success: true,
    reply,
    intent: String(safe.intent || (outOfScope ? "out_of_scope" : "study_qa")),
    outOfScope,
    needsClarification,
    clarificationQuestion: safe.clarification_question
      ? String(safe.clarification_question).trim()
      : null,
    busyBlockDraft:
      safe.busy_block_draft &&
      typeof safe.busy_block_draft === "object" &&
      safe.busy_block_draft.date
        ? {
            title: String(safe.busy_block_draft.title || "Việc cá nhân").trim(),
            date: String(safe.busy_block_draft.date).trim(),
            startTime: String(safe.busy_block_draft.start_time || "").trim(),
            endTime: String(safe.busy_block_draft.end_time || "").trim(),
            note: safe.busy_block_draft.note
              ? String(safe.busy_block_draft.note).trim()
              : null,
          }
        : null,
    schedulePlanRequest:
      safe.schedule_plan_request && typeof safe.schedule_plan_request === "object"
        ? {
            horizonDays: Number(safe.schedule_plan_request.horizon_days || 7),
            requestedSessions: safe.schedule_plan_request.requested_sessions
              ? Number(safe.schedule_plan_request.requested_sessions)
              : null,
            startOffsetDays: safe.schedule_plan_request.start_offset_days
              ? Number(safe.schedule_plan_request.start_offset_days)
              : 0,
            maxDailyMinutes: safe.schedule_plan_request.max_daily_minutes
              ? Number(safe.schedule_plan_request.max_daily_minutes)
              : null,
            preferredSessionMinutes: safe.schedule_plan_request
              .preferred_session_minutes
              ? Number(safe.schedule_plan_request.preferred_session_minutes)
              : null,
            preferredPeriod:
              safe.schedule_plan_request.preferred_period === "morning" ||
              safe.schedule_plan_request.preferred_period === "afternoon" ||
              safe.schedule_plan_request.preferred_period === "evening"
                ? safe.schedule_plan_request.preferred_period
                : null,
            avoidedPeriods: Array.isArray(
              safe.schedule_plan_request.avoided_periods
            )
              ? safe.schedule_plan_request.avoided_periods
                  .map((x: any) => String(x))
                  .filter(
                    (x: string) =>
                      x === "morning" || x === "afternoon" || x === "evening"
                  )
              : [],
            focusSubjectNames: Array.isArray(
              safe.schedule_plan_request.focus_subject_names
            )
              ? safe.schedule_plan_request.focus_subject_names.map((x: any) =>
                  String(x)
                )
              : [],
          }
        : null,
  };
}
