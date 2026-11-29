// JSON Schema cho phản hồi nhận diện lịch thi từ Gemini Vision AI (Phase 7B.1)
export const EXAM_SCHEDULE_JSON_SCHEMA = {
  type: "object",
  properties: {
    success: { type: "boolean" },
    title: { type: "string" },
    exams: {
      type: "array",
      items: {
        type: "object",
        properties: {
          subjectName: {
            type: "string",
            description: "Tên môn học / học phần thi (lược bỏ mã môn)",
          },
          examDate: {
            type: "string",
            description: "Ngày thi định dạng YYYY-MM-DD",
          },
          startTime: {
            type: "string",
            description: "Giờ bắt đầu thi định dạng HH:mm (24 giờ)",
          },
          endTime: {
            type: "string",
            description: "Giờ kết thúc thi định dạng HH:mm hoặc chuỗi rỗng nếu không có",
          },
          location: {
            type: "string",
            description: "Phòng thi hoặc địa điểm thi (hoặc rỗng nếu không có)",
          },
          format: {
            type: "string",
            description: "Hình thức thi: Tự luận, Trắc nghiệm, Vấn đáp, Thực hành, Tiểu luận...",
          },
          notes: {
            type: "string",
            description: "Số báo danh, ca thi, hoặc ghi chú thêm",
          },
          needsReview: {
            type: "boolean",
            description: "True nếu thiếu thông tin ngày, giờ hoặc chữ bị mờ khó đọc",
          },
          reviewReasons: {
            type: "array",
            items: { type: "string" },
            description: "Lý do cần người dùng xác nhận lại",
          },
        },
        required: ["subjectName", "examDate", "startTime"],
      },
    },
    warnings: {
      type: "array",
      items: { type: "string" },
    },
  },
  required: ["success", "exams"],
};
