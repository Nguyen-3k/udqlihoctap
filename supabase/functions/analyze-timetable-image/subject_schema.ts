// JSON Schema cho phản hồi nhận diện danh sách môn học từ Gemini Vision AI (Phase 7B.1)
export const SUBJECT_LIST_JSON_SCHEMA = {
  type: "object",
  properties: {
    success: { type: "boolean" },
    title: { type: "string" },
    subjects: {
      type: "array",
      items: {
        type: "object",
        properties: {
          name: {
            type: "string",
            description: "Tên môn học (lược bỏ mã môn, số tín chỉ, giảng viên)",
          },
        },
        required: ["name"],
      },
    },
    warnings: {
      type: "array",
      items: { type: "string" },
    },
  },
  required: ["success", "subjects"],
};
