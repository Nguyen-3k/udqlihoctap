# ExamPilot

Ứng dụng Flutter/Dart quản lý kế hoạch, theo dõi quá trình tự học và lập lịch thông minh dành cho sinh viên.

## Kiến trúc AI & Dữ liệu

| Chức năng | Công nghệ sử dụng |
|---|---|
| Lưu trữ dữ liệu cục bộ | SQLite (`sqflite`) |
| AI Chatbot & tư vấn kế hoạch | Qwen3:1.7B chạy cục bộ qua Ollama (`/api/chat`) |
| Tính toán lịch học thực tế | `SmartSchedulingEngine` (offline, deterministic) |
| Xác nhận & lưu lịch học | `SmartTimetableSaveCoordinator` (SQLite transaction) |
| Nhận diện ảnh thời khóa biểu & lịch thi | Google Gemini qua Supabase Edge Function (`analyze-timetable-image`) |
| Nhận diện file Excel / CSV | Parser cục bộ (`excel`, `csv`, OOXML fallback) |
| OCR ngoại tuyến trên thiết bị | Google ML Kit On-Device Text Recognition |

## Yêu cầu môi trường

- Flutter SDK (Dart `^3.11.0`)
- Android SDK (nếu build hoặc chạy trên thiết bị Android)
- Ollama (nếu sử dụng AI Chatbot / tư vấn Qwen3:1.7B trên mạng LAN)
- Tài khoản / dự án Supabase (nếu sử dụng tính năng Gemini OCR qua Edge Function)

## 1. Cài đặt Flutter dependencies

```bash
flutter pub get
```

## 2. Chạy ứng dụng

Chạy trên thiết bị Android hoặc emulator đã kết nối:

```bash
flutter run \
  --dart-define=SUPABASE_URL=https://<your-project-ref>.supabase.co \
  --dart-define=SUPABASE_ANON_KEY=<your-supabase-anon-key>
```

> **Lưu ý bảo mật:** Không commit API key, `service_role` key, hoặc file `.env` lên Git. Chỉ truyền `SUPABASE_URL` và `SUPABASE_ANON_KEY` (khóa công khai client) qua `--dart-define` khi chạy hoặc build.

## 3. Cấu hình Supabase (cho Gemini OCR ảnh thời khóa biểu & lịch thi)

1. Tạo dự án trên Supabase và cấu hình bảng/RPC theo thư mục `supabase/migrations/`.
2. Thiết lập biến môi trường bí mật trên Supabase Dashboard (`Project Settings -> Edge Functions -> Secrets`):
   - `GEMINI_API_KEY`: khóa Google Gemini API dùng ở phía Edge Function.
   - `GEMINI_MODEL` (tùy chọn): mặc định `gemini-3.8-flash` (có fallback sang `gemini-3-flash-preview` và `gemini-2.5-flash`).
3. Deploy Edge Function `analyze-timetable-image`:

```bash
npx supabase functions deploy analyze-timetable-image
```

## 4. Cài đặt & chạy Ollama (`qwen3:1.7b`) cho mạng LAN

1. Cài đặt Ollama trên máy tính Windows/macOS/Linux và tải model:

```bash
ollama pull qwen3:1.7b
```

2. Cho phép Ollama lắng nghe kết nối trong mạng LAN (Windows PowerShell):

```powershell
$env:OLLAMA_HOST="0.0.0.0:11434"
ollama serve
```

3. Kiểm tra lại trên trình duyệt hoặc terminal:
   - `http://<PC-LAN-IP>:11434/api/tags`

## 5. Điều kiện để điện thoại Android kết nối Ollama qua LAN

- Điện thoại Android và máy tính chạy Ollama phải kết nối **cùng một mạng Wi-Fi / LAN**.
- Firewall trên máy tính phải mở cổng `11434` cho mạng nội bộ (Private Network).
- URL mặc định trong `lib/services/ai/ollama_config.dart` là `http://192.168.1.11:11434` (đã khai báo trong `android/app/src/main/res/xml/network_security_config.xml`). Nếu IP máy tính của bạn khác, hãy truyền qua `--dart-define`:

```bash
flutter run --dart-define=OLLAMA_BASE_URL=http://<YOUR_PC_LAN_IP>:11434
```

*(Nếu dùng IP khác `192.168.1.11` trên Android 9+, cần cập nhật thêm domain tương ứng trong `android/app/src/main/res/xml/network_security_config.xml` để cho phép HTTP nội bộ).*

## 6. Giới hạn khi chạy offline hoặc khi dịch vụ AI không khả dụng

- **Khi Ollama offline / không cùng Wi-Fi:**
  - Chatbot vẫn mở được lịch sử hội thoại cũ từ SQLite, trả lời các câu hỏi tra cứu dữ liệu cục bộ (lịch học hôm nay, công việc, deadline, tiến độ) và tạo đề xuất lịch học qua `SmartSchedulingEngine`.
  - Các câu hỏi hội thoại tự do cần Qwen sẽ hiển thị thông báo không kết nối được Ollama (không tự chuyển sang dịch vụ cloud khác).
- **Khi Gemini / Supabase không khả dụng hoặc hết hạn mức:**
  - Tính năng nhập ảnh thời khóa biểu vẫn có thể chuyển sang **Google ML Kit On-Device OCR** hoặc nhập thủ công từ **Excel (`.xlsx`) / CSV (`.csv`)** hoàn toàn ngoại tuyến.

## 7. Kiểm thử & kiểm tra tĩnh

```bash
flutter analyze
flutter test
```
