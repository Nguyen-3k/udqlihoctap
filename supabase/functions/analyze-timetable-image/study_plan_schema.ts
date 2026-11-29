// JSON Schema cho phản hồi tạo kế hoạch ôn thi từ Gemini AI (Phase 7C)
export const STUDY_PLAN_JSON_SCHEMA = {
  type: "object",
  properties: {
    success: { type: "boolean" },
    planName: {
      type: "string",
      description: "Tên tổng thể của kế hoạch ôn thi",
    },
    overview: {
      type: "string",
      description: "Tóm tắt chiến lược ôn tập và lời khuyên chung",
    },
    sessions: {
      type: "array",
      items: {
        type: "object",
        properties: {
          slotId: {
            type: "string",
            description: "ID khung giờ trống được chọn từ available_slots",
          },
          subjectId: {
            type: "string",
            description: "ID môn học tương ứng",
          },
          subjectName: {
            type: "string",
            description: "Tên môn học",
          },
          sessionNumber: {
            type: "integer",
            description: "Số thứ tự buổi ôn của môn này (1, 2, 3...)",
          },
          title: {
            type: "string",
            description: "Tên buổi học (ví dụ: Buổi 1: Ôn tập kiến thức nền tảng)",
          },
          content: {
            type: "string",
            description: "Nội dung hoặc mục tiêu cụ thể cần hoàn thành trong buổi ôn",
          },
          date: {
            type: "string",
            description: "Ngày học (YYYY-MM-DD) lấy đúng từ available_slots",
          },
          startTime: {
            type: "string",
            description: "Giờ bắt đầu (HH:mm) lấy đúng từ available_slots",
          },
          endTime: {
            type: "string",
            description: "Giờ kết thúc (HH:mm) lấy đúng từ available_slots",
          },
          estimatedMinutes: {
            type: "integer",
            description: "Thời lượng ôn tập dự kiến (phút)",
          },
          notes: {
            type: "string",
            description: "Gợi ý tài liệu, phương pháp ôn tập hoặc bài tập trọng tâm",
          },
        },
        required: [
          "slotId",
          "subjectId",
          "subjectName",
          "sessionNumber",
          "title",
          "content",
          "date",
          "startTime",
          "endTime",
        ],
      },
      description: "Danh sách các buổi ôn tập được lên lịch vào các khung giờ trống",
    },
    unfulfilledRequests: {
      type: "array",
      items: {
        type: "object",
        properties: {
          subjectName: { type: "string" },
          requestedSessions: { type: "integer" },
          scheduledSessions: { type: "integer" },
          reason: { type: "string" },
        },
        required: ["subjectName", "requestedSessions", "scheduledSessions", "reason"],
      },
      description: "Các yêu cầu không thể bố trí đủ số buổi do thiếu khung giờ trống",
    },
    warnings: {
      type: "array",
      items: { type: "string" },
      description: "Cảnh báo hoặc lưu ý cho sinh viên về tiến độ ôn tập",
    },
  },
  required: ["sessions"],
};
