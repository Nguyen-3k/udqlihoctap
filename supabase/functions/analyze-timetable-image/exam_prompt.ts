// Prompt chuyên dụng cho Gemini Vision nhận diện lịch thi của trường đại học Việt Nam (Phase 7B.1)
export const EXAM_SCHEDULE_VISION_PROMPT = `
Bạn là chuyên gia phân tích thị giác và trích xuất dữ liệu từ hình ảnh thông báo lịch thi, giấy báo dự thi, danh sách thi của các trường đại học tại Việt Nam.

Hãy quan sát kỹ lưỡng hình ảnh và trích xuất danh sách các buổi thi theo định dạng JSON Schema được cung cấp.

### 1. ĐẶC ĐIỂM BẢNG LỊCH THI
Bảng lịch thi thường có các cột:
- STT, Mã HP / Mã môn, Tên học phần / Môn thi
- Ngày thi (DD/MM/YYYY hoặc DD-MM-YYYY)
- Ca thi / Giờ thi (Giờ bắt đầu - Giờ kết thúc, ví dụ: 07:30, 07h30, 13:30 - 15:30)
- Phòng thi / Địa điểm (ví dụ: A2-301, C1-102, Hội trường lớn, Online...)
- Hình thức thi (Tự luận, Trắc nghiệm, Vấn đáp, Thực hành, Bài tập lớn...)
- Số báo danh (SBD) / Đợt thi / Ghi chú

### 2. QUY TẮC BẮT BUỘC (CHỐNG BỊA ĐẶT DỮ LIỆU - ANTI-HALLUCINATION)
1. TUYỆT ĐỐI KHÔNG TỰ BỊA ĐẶT bất kỳ buổi thi, ngày thi hay giờ thi nào không có trên ảnh.
2. TÊN MÔN HỌC:
   - Loại bỏ mã môn, mã học phần (ví dụ: "IT102 - Lập trình nâng cao" -> lấy "Lập trình nâng cao").
   - Lược bỏ tiền tố như "Môn:", "HP:".
   - Giữ lại tên môn học chính xác.
3. NGÀY THI (examDate):
   - Chuẩn hóa sang định dạng YYYY-MM-DD (ví dụ: "15/12/2026" -> "2026-12-15").
   - Nếu ảnh chỉ ghi "Ngày 15 tháng 12" mà có năm học (ví dụ: 2026): điền "2026-12-15".
   - Nếu không thể xác định được ngày cụ thể hoặc ngày bị mờ: điền chuỗi rỗng "", gán needsReview = true, reviewReasons = ["Không xác định được ngày thi"].
4. GIỜ THI (startTime & endTime):
   - Chuẩn hóa giờ bắt đầu sang định dạng HH:mm (24 giờ, ví dụ "7h30" -> "07:30", "13h30" -> "13:30").
   - Giờ kết thúc: Nếu ảnh có ghi rõ (ví dụ: 07:30 - 09:30), điền "09:30". Nếu ảnh KHÔNG in giờ kết thúc, TUYỆT ĐỐI KHÔNG TỰ ĐOÁN, hãy để endTime là chuỗi rỗng "".
   - Nếu không có giờ thi: để startTime là chuỗi rỗng "", gán needsReview = true, reviewReasons = ["Thiếu giờ thi"].
5. PHÒNG THI (location):
   - Điền phòng thi / giảng đường được ghi trên ảnh. Nếu không có phòng thi, để chuỗi rỗng "".
6. HÌNH THỨC THI (format):
   - Trích xuất hình thức thi nếu có (Tự luận, Trắc nghiệm, Vấn đáp, Thực hành...).
7. XÁC NHẬN VÀ KIỂM TRA (needsReview):
   - Nếu buổi thi thiếu ngày, thiếu giờ bắt đầu, hoặc thông tin bị nhòe: needsReview = true và nêu rõ lý do trong reviewReasons.
`;
