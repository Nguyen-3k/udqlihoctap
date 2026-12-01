-- Relax AI Assistant quota & rate limits for personal/project usage
-- Does NOT touch ai_assistant_usage_logs or OCR limits (gemini_usage_config / gemini_usage_logs).

INSERT INTO public.ai_assistant_usage_config (
  id,
  max_input_tokens,
  max_output_tokens,
  max_requests_per_minute_device,
  max_requests_per_day_device,
  max_in_flight_device,
  max_requests_per_day_global,
  in_flight_timeout_seconds,
  updated_at
)
VALUES (1, 4000, 1200, 5, 100, 2, 500, 60, NOW())
ON CONFLICT (id) DO UPDATE SET
  max_output_tokens = EXCLUDED.max_output_tokens,
  max_requests_per_minute_device = EXCLUDED.max_requests_per_minute_device,
  max_requests_per_day_device = EXCLUDED.max_requests_per_day_device,
  max_in_flight_device = EXCLUDED.max_in_flight_device,
  max_requests_per_day_global = EXCLUDED.max_requests_per_day_global,
  updated_at = NOW();
