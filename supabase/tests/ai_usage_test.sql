-- Development-only checks for the AI daily quota.
-- Run with a Supabase development database; all changes are rolled back.
BEGIN;

CREATE TEMP TABLE ai_quota_test_ids (user_a UUID NOT NULL);

INSERT INTO ai_quota_test_ids (user_a)
SELECT id FROM auth.users ORDER BY id LIMIT 1;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM ai_quota_test_ids) THEN
        RAISE EXCEPTION 'One development auth.users row is required for AI quota tests';
    END IF;
END;
$$;

-- The quota allows exactly p_limit calls per day.
DO $$
DECLARE
    v_user UUID := (SELECT user_a FROM ai_quota_test_ids);
BEGIN
    DELETE FROM public.ai_usage WHERE user_id = v_user;

    IF NOT public.consume_ai_quota(v_user, 2) THEN
        RAISE EXCEPTION 'First call should be allowed';
    END IF;
    IF NOT public.consume_ai_quota(v_user, 2) THEN
        RAISE EXCEPTION 'Second call should be allowed';
    END IF;
    IF public.consume_ai_quota(v_user, 2) THEN
        RAISE EXCEPTION 'Third call should be refused with limit 2';
    END IF;
    IF (SELECT request_count FROM public.ai_usage WHERE user_id = v_user AND usage_date = CURRENT_DATE) <> 2 THEN
        RAISE EXCEPTION 'Refused calls must not be counted';
    END IF;
    IF public.consume_ai_quota(v_user, 0) THEN
        RAISE EXCEPTION 'A zero limit must refuse every call';
    END IF;
END;
$$;

-- Clients cannot call the function or read the table.
GRANT SELECT ON ai_quota_test_ids TO authenticated, anon, service_role;

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', user_a::TEXT, true) FROM ai_quota_test_ids;

DO $$
BEGIN
    BEGIN
        PERFORM public.consume_ai_quota((SELECT user_a FROM ai_quota_test_ids), 100);
        RAISE EXCEPTION 'authenticated must not execute consume_ai_quota';
    EXCEPTION
        WHEN insufficient_privilege THEN NULL;
    END;

    BEGIN
        PERFORM 1 FROM public.ai_usage;
        RAISE EXCEPTION 'authenticated must not read ai_usage';
    EXCEPTION
        WHEN insufficient_privilege THEN NULL;
    END;
END;
$$;

RESET ROLE;
SET LOCAL ROLE anon;

DO $$
BEGIN
    BEGIN
        PERFORM public.consume_ai_quota((SELECT user_a FROM ai_quota_test_ids), 100);
        RAISE EXCEPTION 'anon must not execute consume_ai_quota';
    EXCEPTION
        WHEN insufficient_privilege THEN NULL;
    END;
END;
$$;

-- The Edge Function calls the quota with the service role.
RESET ROLE;
SET LOCAL ROLE service_role;

DO $$
BEGIN
    IF NOT public.consume_ai_quota((SELECT user_a FROM ai_quota_test_ids), 100) THEN
        RAISE EXCEPTION 'service_role should be able to consume the quota';
    END IF;
END;
$$;

RESET ROLE;
ROLLBACK;
