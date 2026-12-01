# ExamPilot Separate AI Provider Benchmark

Đánh giá độc lập kiến trúc phân chia vai trò:
- **GPT (Chat Candidate)**: Hội thoại tự nhiên, tiếng Việt, duy trì ngữ cảnh, tư vấn học tập.
- **Gemini (Chat Baseline + Specialist)**: Baseline hội thoại & chuyên gia OCR / trích xuất dữ liệu có cấu trúc.

> **BENCHMARK ONLY**: Thư mục này hoàn toàn tách biệt khỏi ứng dụng Flutter và Supabase Edge Function Production. Không chứa API key.

## Biến môi trường

```powershell
$env:OPENAI_API_KEY = "sk-..."
$env:GEMINI_API_KEY = "AIza..."
```

Nếu thiếu một trong hai biến môi trường, runner vẫn chạy provider còn lại và đánh dấu phần thiếu key là `BLOCKED`.

## Lệnh chạy

- Kiểm tra cấu trúc kịch bản, fixture và evaluator (không cần API key):
  ```powershell
  node tools/ai-benchmark/runner/run_benchmark.mjs --validate
  ```
- Chạy benchmark đầy đủ:
  ```powershell
  node tools/ai-benchmark/runner/run_benchmark.mjs --mode=all
  ```

## Thang điểm Chat (100 điểm)

1. Hiểu ý định và tiếng Việt: **20**
2. Duy trì ngữ cảnh: **25**
3. Xử lý yêu cầu nối tiếp: **20**
4. Tư vấn học tập: **10**
5. Độ chính xác cấu trúc JSON: **10**
6. Độ ổn định: **10**
7. Chi phí: **5**
