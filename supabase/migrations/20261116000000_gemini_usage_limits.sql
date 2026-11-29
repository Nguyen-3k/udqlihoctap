-- Migration: 20261116000000_gemini_usage_limits.sql
-- Description: Schema and atomic RPC functions for Gemini API usage limits, cost protection, and token tracking (Phase 7B.0)

-- 1. Configuration Table (Configurable limits without redeploying code)
CREATE TABLE IF NOT EXISTS public.gemini_usage_config (
    id INT PRIMARY KEY DEFAULT 1 CHECK (id = 1),
    max_requests_per_day_device INT NOT NULL DEFAULT 2,
    max_requests_per_minute_device INT NOT NULL DEFAULT 2,
    max_in_flight_device INT NOT NULL DEFAULT 1,
    max_requests_per_day_global INT NOT NULL DEFAULT 100,
    max_output_tokens INT NOT NULL DEFAULT 2048,
    in_flight_timeout_seconds INT NOT NULL DEFAULT 120,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Seed initial default configuration row
INSERT INTO public.gemini_usage_config (
    id,
    max_requests_per_day_device,
    max_requests_per_minute_device,
    max_in_flight_device,
    max_requests_per_day_global,
    max_output_tokens,
    in_flight_timeout_seconds,
    updated_at
) VALUES (
    1,
    2,
    2,
    1,
    100,
    2048,
    120,
    now()
) ON CONFLICT (id) DO NOTHING;

-- 2. Gemini Usage Logs Table
CREATE TABLE IF NOT EXISTS public.gemini_usage_logs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    installation_id TEXT NOT NULL,
    client_ip TEXT,
    feature TEXT NOT NULL DEFAULT 'timetable_analysis',
    request_id TEXT NOT NULL UNIQUE,
    model TEXT NOT NULL DEFAULT 'gemini-3.8-flash',
    prompt_tokens INT NOT NULL DEFAULT 0,
    output_tokens INT NOT NULL DEFAULT 0,
    total_tokens INT NOT NULL DEFAULT 0,
    status TEXT NOT NULL, -- 'processing', 'success', 'failed', 'timeout', 'rate_limited'
    error_code TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    latency_ms INT NOT NULL DEFAULT 0
);

-- 3. Optimal Indexes for High Performance & Quota Checks
CREATE INDEX IF NOT EXISTS idx_gemini_usage_device_created 
    ON public.gemini_usage_logs (installation_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_gemini_usage_global_created 
    ON public.gemini_usage_logs (created_at DESC);

CREATE INDEX IF NOT EXISTS idx_gemini_usage_in_flight 
    ON public.gemini_usage_logs (installation_id, status) 
    WHERE status = 'processing';

CREATE INDEX IF NOT EXISTS idx_gemini_usage_ip_created 
    ON public.gemini_usage_logs (client_ip, created_at DESC) 
    WHERE client_ip IS NOT NULL;

-- 4. Row Level Security (RLS) & Access Controls
-- Protect usage logs from client-side tampering
ALTER TABLE public.gemini_usage_config ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.gemini_usage_logs ENABLE ROW LEVEL SECURITY;

-- Deny direct access to public anon/authenticated users
REVOKE ALL ON public.gemini_usage_config FROM anon, authenticated;
REVOKE ALL ON public.gemini_usage_logs FROM anon, authenticated;

-- Grant access to service_role (used by Supabase Edge Functions)
GRANT ALL ON public.gemini_usage_config TO service_role;
GRANT ALL ON public.gemini_usage_logs TO service_role;

-- 5. Atomic RPC: check_and_acquire_gemini_quota
-- Performs concurrency check, rate limits, daily limits, anti-replay, and acquires lock atomically
CREATE OR REPLACE FUNCTION public.check_and_acquire_gemini_quota(
    p_installation_id TEXT,
    p_client_ip TEXT,
    p_request_id TEXT,
    p_feature TEXT DEFAULT 'timetable_analysis',
    p_model TEXT DEFAULT 'gemini-3.8-flash'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_config public.gemini_usage_config%ROWTYPE;
    v_now TIMESTAMPTZ := now();
    v_today_start TIMESTAMPTZ;
    v_next_day_start TIMESTAMPTZ;
    v_device_in_flight INT;
    v_device_minute_count INT;
    v_device_daily_count INT;
    v_global_daily_count INT;
    v_remaining_daily INT;
BEGIN
    -- 1. Load configuration (with fallback defaults if missing)
    SELECT * INTO v_config FROM public.gemini_usage_config WHERE id = 1;
    IF NOT FOUND THEN
        v_config.max_requests_per_day_device := 2;
        v_config.max_requests_per_minute_device := 2;
        v_config.max_in_flight_device := 1;
        v_config.max_requests_per_day_global := 100;
        v_config.in_flight_timeout_seconds := 120;
    END IF;

    -- Calculate UTC day boundaries
    v_today_start := date_trunc('day', v_now AT TIME ZONE 'UTC') AT TIME ZONE 'UTC';
    v_next_day_start := v_today_start + interval '1 day';

    -- 2. Anti-replay check: ensure request_id is unique
    IF EXISTS (SELECT 1 FROM public.gemini_usage_logs WHERE request_id = p_request_id) THEN
        RETURN jsonb_build_object(
            'allowed', false,
            'error_code', 'DUPLICATE_REQUEST',
            'message', 'Yêu cầu này đã được tiếp nhận hoặc đang xử lý.'
        );
    END IF;

    -- 3. Auto-clear stale in-flight locks (> in_flight_timeout_seconds) to prevent permanent lockout
    UPDATE public.gemini_usage_logs
    SET status = 'timeout', error_code = 'TIMEOUT_CLEARED'
    WHERE installation_id = p_installation_id
      AND status = 'processing'
      AND created_at < (v_now - (v_config.in_flight_timeout_seconds || ' seconds')::interval);

    -- 4. Check active in-flight request lock for this device
    SELECT COUNT(*) INTO v_device_in_flight
    FROM public.gemini_usage_logs
    WHERE installation_id = p_installation_id
      AND status = 'processing';

    IF v_device_in_flight >= v_config.max_in_flight_device THEN
        RETURN jsonb_build_object(
            'allowed', false,
            'error_code', 'REQUEST_IN_PROGRESS',
            'message', 'Thiết bị đang có yêu cầu phân tích AI đang xử lý. Vui lòng đợi trong giây lát.'
        );
    END IF;

    -- 5. Check burst rate limit (requests in the last 1 minute)
    SELECT COUNT(*) INTO v_device_minute_count
    FROM public.gemini_usage_logs
    WHERE (installation_id = p_installation_id OR (p_client_ip IS NOT NULL AND client_ip = p_client_ip))
      AND created_at >= (v_now - interval '1 minute')
      AND status IN ('processing', 'success', 'failed');

    IF v_device_minute_count >= v_config.max_requests_per_minute_device THEN
        RETURN jsonb_build_object(
            'allowed', false,
            'error_code', 'RATE_LIMITED',
            'message', 'Bạn đã gửi yêu cầu quá nhanh. Vui lòng đợi 1 phút trước khi thử lại.',
            'retry_after_seconds', 60
        );
    END IF;

    -- 6. Check device daily usage limit (UTC day)
    SELECT COUNT(*) INTO v_device_daily_count
    FROM public.gemini_usage_logs
    WHERE installation_id = p_installation_id
      AND created_at >= v_today_start
      AND status IN ('processing', 'success', 'failed');

    IF v_device_daily_count >= v_config.max_requests_per_day_device THEN
        RETURN jsonb_build_object(
            'allowed', false,
            'error_code', 'DAILY_LIMIT_REACHED',
            'message', 'Bạn đã sử dụng hết hạn mức phân tích AI trong ngày (tối đa ' || v_config.max_requests_per_day_device || ' lượt/ngày).',
            'remaining_daily', 0,
            'total_daily_limit', v_config.max_requests_per_day_device,
            'reset_at', v_next_day_start
        );
    END IF;

    -- 7. Check global daily limit system-wide
    SELECT COUNT(*) INTO v_global_daily_count
    FROM public.gemini_usage_logs
    WHERE created_at >= v_today_start
      AND status IN ('processing', 'success', 'failed');

    IF v_global_daily_count >= v_config.max_requests_per_day_global THEN
        RETURN jsonb_build_object(
            'allowed', false,
            'error_code', 'GLOBAL_LIMIT_REACHED',
            'message', 'Hệ thống đã đạt giới hạn yêu cầu AI trong ngày. Vui lòng thử lại vào ngày mai.',
            'remaining_daily', 0,
            'total_daily_limit', v_config.max_requests_per_day_device,
            'reset_at', v_next_day_start
        );
    END IF;

    -- 8. All checks passed: insert 'processing' lock atomically
    INSERT INTO public.gemini_usage_logs (
        installation_id,
        client_ip,
        feature,
        request_id,
        model,
        status,
        created_at
    ) VALUES (
        p_installation_id,
        p_client_ip,
        p_feature,
        p_request_id,
        p_model,
        'processing',
        v_now
    );

    v_remaining_daily := GREATEST(0, v_config.max_requests_per_day_device - v_device_daily_count - 1);

    RETURN jsonb_build_object(
        'allowed', true,
        'remaining_daily', v_remaining_daily,
        'total_daily_limit', v_config.max_requests_per_day_device,
        'reset_at', v_next_day_start
    );
END;
$$;

-- 6. Atomic RPC: release_gemini_quota
-- Updates final status, token usage, latency, and error code upon completion
CREATE OR REPLACE FUNCTION public.release_gemini_quota(
    p_request_id TEXT,
    p_status TEXT,
    p_prompt_tokens INT DEFAULT 0,
    p_output_tokens INT DEFAULT 0,
    p_total_tokens INT DEFAULT 0,
    p_latency_ms INT DEFAULT 0,
    p_error_code TEXT DEFAULT NULL
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
    UPDATE public.gemini_usage_logs
    SET status = p_status,
        prompt_tokens = COALESCE(p_prompt_tokens, 0),
        output_tokens = COALESCE(p_output_tokens, 0),
        total_tokens = COALESCE(p_total_tokens, 0),
        latency_ms = COALESCE(p_latency_ms, 0),
        error_code = p_error_code
    WHERE request_id = p_request_id;
END;
$$;

-- 7. Query RPC: get_device_gemini_quota
-- Allows client to read remaining daily quota and reset time without processing an image
CREATE OR REPLACE FUNCTION public.get_device_gemini_quota(
    p_installation_id TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
    v_config public.gemini_usage_config%ROWTYPE;
    v_now TIMESTAMPTZ := now();
    v_today_start TIMESTAMPTZ;
    v_next_day_start TIMESTAMPTZ;
    v_device_daily_count INT;
    v_remaining_daily INT;
BEGIN
    SELECT * INTO v_config FROM public.gemini_usage_config WHERE id = 1;
    IF NOT FOUND THEN
        v_config.max_requests_per_day_device := 2;
    END IF;

    v_today_start := date_trunc('day', v_now AT TIME ZONE 'UTC') AT TIME ZONE 'UTC';
    v_next_day_start := v_today_start + interval '1 day';

    SELECT COUNT(*) INTO v_device_daily_count
    FROM public.gemini_usage_logs
    WHERE installation_id = p_installation_id
      AND created_at >= v_today_start
      AND status IN ('processing', 'success', 'failed');

    v_remaining_daily := GREATEST(0, v_config.max_requests_per_day_device - v_device_daily_count);

    RETURN jsonb_build_object(
        'success', true,
        'remaining_daily', v_remaining_daily,
        'total_daily_limit', v_config.max_requests_per_day_device,
        'reset_at', v_next_day_start
    );
END;
$$;

-- Grant execution of RPC functions to service_role and anon
GRANT EXECUTE ON FUNCTION public.check_and_acquire_gemini_quota TO service_role;
GRANT EXECUTE ON FUNCTION public.release_gemini_quota TO service_role;
GRANT EXECUTE ON FUNCTION public.get_device_gemini_quota TO service_role, anon, authenticated;
