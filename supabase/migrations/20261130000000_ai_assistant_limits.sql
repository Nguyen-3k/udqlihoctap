-- Centralized quota/rate limits for ExamPilot AI Study Assistant
-- Completely isolated from timetable/exam OCR limits (gemini_usage_config / gemini_usage_logs)
-- so AI Assistant (5/min, 20/day, 1 in-flight, 100 global/day) never breaks OCR (2/day).

CREATE TABLE IF NOT EXISTS public.ai_assistant_usage_config (
  id INTEGER PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  max_input_tokens INTEGER NOT NULL DEFAULT 4000,
  max_output_tokens INTEGER NOT NULL DEFAULT 800,
  max_requests_per_minute_device INTEGER NOT NULL DEFAULT 5,
  max_requests_per_day_device INTEGER NOT NULL DEFAULT 20,
  max_in_flight_device INTEGER NOT NULL DEFAULT 1,
  max_requests_per_day_global INTEGER NOT NULL DEFAULT 100,
  in_flight_timeout_seconds INTEGER NOT NULL DEFAULT 60,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO public.ai_assistant_usage_config (
  id,
  max_input_tokens,
  max_output_tokens,
  max_requests_per_minute_device,
  max_requests_per_day_device,
  max_in_flight_device,
  max_requests_per_day_global,
  in_flight_timeout_seconds
)
VALUES (1, 4000, 800, 5, 20, 1, 100, 60)
ON CONFLICT (id) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.ai_assistant_usage_logs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  request_id TEXT NOT NULL UNIQUE,
  installation_id TEXT NOT NULL,
  client_ip TEXT,
  model TEXT,
  status TEXT NOT NULL DEFAULT 'processing',
  error_code TEXT,
  prompt_tokens INTEGER NOT NULL DEFAULT 0,
  output_tokens INTEGER NOT NULL DEFAULT 0,
  total_tokens INTEGER NOT NULL DEFAULT 0,
  latency_ms INTEGER NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  completed_at TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS idx_ai_assistant_logs_install_created
  ON public.ai_assistant_usage_logs (installation_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_ai_assistant_logs_created_status
  ON public.ai_assistant_usage_logs (created_at, status);

ALTER TABLE public.ai_assistant_usage_config ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ai_assistant_usage_logs ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "No direct client access to ai_assistant_usage_config"
  ON public.ai_assistant_usage_config;
CREATE POLICY "No direct client access to ai_assistant_usage_config"
  ON public.ai_assistant_usage_config
  FOR ALL
  USING (false)
  WITH CHECK (false);

DROP POLICY IF EXISTS "No direct client access to ai_assistant_usage_logs"
  ON public.ai_assistant_usage_logs;
CREATE POLICY "No direct client access to ai_assistant_usage_logs"
  ON public.ai_assistant_usage_logs
  FOR ALL
  USING (false)
  WITH CHECK (false);

CREATE OR REPLACE FUNCTION public.check_and_acquire_ai_assistant_quota(
    p_installation_id TEXT,
    p_client_ip TEXT,
    p_request_id TEXT,
    p_model TEXT DEFAULT 'gemini-3.8-flash'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_config public.ai_assistant_usage_config%ROWTYPE;
    v_now TIMESTAMPTZ := now();
    v_today_start TIMESTAMPTZ;
    v_next_day_start TIMESTAMPTZ;
    v_device_in_flight INT;
    v_device_minute_count INT;
    v_device_daily_count INT;
    v_global_daily_count INT;
    v_remaining_daily INT;
BEGIN
    SELECT * INTO v_config FROM public.ai_assistant_usage_config WHERE id = 1;
    IF NOT FOUND THEN
        v_config.max_requests_per_day_device := 20;
        v_config.max_requests_per_minute_device := 5;
        v_config.max_in_flight_device := 1;
        v_config.max_requests_per_day_global := 100;
        v_config.in_flight_timeout_seconds := 60;
    END IF;

    v_today_start := date_trunc('day', v_now AT TIME ZONE 'UTC') AT TIME ZONE 'UTC';
    v_next_day_start := v_today_start + interval '1 day';

    IF EXISTS (SELECT 1 FROM public.ai_assistant_usage_logs WHERE request_id = p_request_id) THEN
        RETURN jsonb_build_object(
            'allowed', false,
            'error_code', 'DUPLICATE_REQUEST',
            'message', 'Yêu cầu này đã được tiếp nhận hoặc đang xử lý.'
        );
    END IF;

    UPDATE public.ai_assistant_usage_logs
    SET status = 'timeout', error_code = 'TIMEOUT_CLEARED'
    WHERE installation_id = p_installation_id
      AND status = 'processing'
      AND created_at < (v_now - (v_config.in_flight_timeout_seconds || ' seconds')::interval);

    SELECT COUNT(*) INTO v_device_in_flight
    FROM public.ai_assistant_usage_logs
    WHERE installation_id = p_installation_id
      AND status = 'processing';

    IF v_device_in_flight >= v_config.max_in_flight_device THEN
        RETURN jsonb_build_object(
            'allowed', false,
            'error_code', 'REQUEST_IN_PROGRESS',
            'message', 'Đang có yêu cầu trợ lý AI khác được xử lý. Vui lòng đợi hoàn tất.'
        );
    END IF;

    SELECT COUNT(*) INTO v_device_minute_count
    FROM public.ai_assistant_usage_logs
    WHERE (installation_id = p_installation_id OR (p_client_ip IS NOT NULL AND client_ip = p_client_ip))
      AND created_at >= (v_now - interval '1 minute')
      AND status IN ('processing', 'success', 'failed');

    IF v_device_minute_count >= v_config.max_requests_per_minute_device THEN
        RETURN jsonb_build_object(
            'allowed', false,
            'error_code', 'RATE_LIMITED',
            'message', 'Bạn đã gửi yêu cầu quá nhanh (tối đa ' || v_config.max_requests_per_minute_device || ' lượt/phút). Vui lòng đợi 1 phút.',
            'retry_after_seconds', 60
        );
    END IF;

    SELECT COUNT(*) INTO v_device_daily_count
    FROM public.ai_assistant_usage_logs
    WHERE installation_id = p_installation_id
      AND created_at >= v_today_start
      AND status IN ('processing', 'success', 'failed');

    IF v_device_daily_count >= v_config.max_requests_per_day_device THEN
        RETURN jsonb_build_object(
            'allowed', false,
            'error_code', 'DAILY_LIMIT_REACHED',
            'message', 'Bạn đã đạt giới hạn ' || v_config.max_requests_per_day_device || ' lượt AI Assistant trong ngày.',
            'remaining_daily', 0,
            'total_daily_limit', v_config.max_requests_per_day_device,
            'reset_at', v_next_day_start
        );
    END IF;

    SELECT COUNT(*) INTO v_global_daily_count
    FROM public.ai_assistant_usage_logs
    WHERE created_at >= v_today_start
      AND status IN ('processing', 'success', 'failed');

    IF v_global_daily_count >= v_config.max_requests_per_day_global THEN
        RETURN jsonb_build_object(
            'allowed', false,
            'error_code', 'GLOBAL_LIMIT_REACHED',
            'message', 'Hệ thống AI Assistant đã đạt giới hạn toàn hệ thống trong ngày.',
            'remaining_daily', 0,
            'total_daily_limit', v_config.max_requests_per_day_device,
            'reset_at', v_next_day_start
        );
    END IF;

    INSERT INTO public.ai_assistant_usage_logs (
        request_id,
        installation_id,
        client_ip,
        model,
        status
    )
    VALUES (
        p_request_id,
        p_installation_id,
        p_client_ip,
        p_model,
        'processing'
    );

    v_remaining_daily := GREATEST(0, v_config.max_requests_per_day_device - (v_device_daily_count + 1));

    RETURN jsonb_build_object(
        'allowed', true,
        'remaining_daily', v_remaining_daily,
        'total_daily_limit', v_config.max_requests_per_day_device,
        'reset_at', v_next_day_start
    );
END;
$$;

CREATE OR REPLACE FUNCTION public.release_ai_assistant_quota(
    p_request_id TEXT,
    p_status TEXT,
    p_prompt_tokens INTEGER DEFAULT 0,
    p_output_tokens INTEGER DEFAULT 0,
    p_total_tokens INTEGER DEFAULT 0,
    p_latency_ms INTEGER DEFAULT 0,
    p_error_code TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    UPDATE public.ai_assistant_usage_logs
    SET status = p_status,
        prompt_tokens = COALESCE(p_prompt_tokens, 0),
        output_tokens = COALESCE(p_output_tokens, 0),
        total_tokens = COALESCE(p_total_tokens, 0),
        latency_ms = COALESCE(p_latency_ms, 0),
        error_code = p_error_code,
        completed_at = now()
    WHERE request_id = p_request_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.get_device_ai_assistant_quota(
    p_installation_id TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_config public.ai_assistant_usage_config%ROWTYPE;
    v_now TIMESTAMPTZ := now();
    v_today_start TIMESTAMPTZ;
    v_next_day_start TIMESTAMPTZ;
    v_device_daily_count INT;
    v_remaining_daily INT;
BEGIN
    SELECT * INTO v_config FROM public.ai_assistant_usage_config WHERE id = 1;
    IF NOT FOUND THEN
        v_config.max_requests_per_day_device := 20;
    END IF;

    v_today_start := date_trunc('day', v_now AT TIME ZONE 'UTC') AT TIME ZONE 'UTC';
    v_next_day_start := v_today_start + interval '1 day';

    SELECT COUNT(*) INTO v_device_daily_count
    FROM public.ai_assistant_usage_logs
    WHERE installation_id = p_installation_id
      AND created_at >= v_today_start
      AND status IN ('processing', 'success', 'failed');

    v_remaining_daily := GREATEST(0, v_config.max_requests_per_day_device - v_device_daily_count);

    RETURN jsonb_build_object(
        'success', true,
        'feature', 'ai_assistant',
        'remaining_daily', v_remaining_daily,
        'total_daily_limit', v_config.max_requests_per_day_device,
        'reset_at', v_next_day_start
    );
END;
$$;

GRANT ALL ON public.ai_assistant_usage_config TO service_role;
GRANT ALL ON public.ai_assistant_usage_logs TO service_role;

REVOKE ALL ON FUNCTION public.check_and_acquire_ai_assistant_quota(TEXT, TEXT, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.release_ai_assistant_quota(TEXT, TEXT, INTEGER, INTEGER, INTEGER, INTEGER, TEXT) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.check_and_acquire_ai_assistant_quota(TEXT, TEXT, TEXT, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.release_ai_assistant_quota(TEXT, TEXT, INTEGER, INTEGER, INTEGER, INTEGER, TEXT) TO service_role;
GRANT EXECUTE ON FUNCTION public.get_device_ai_assistant_quota(TEXT) TO service_role, anon, authenticated;
