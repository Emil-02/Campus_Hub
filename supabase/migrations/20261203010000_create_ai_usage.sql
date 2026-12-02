-- Kuota harian fitur AI per user. Hanya Edge Function `gemini` (service role)
-- yang boleh menulis dan memanggil fungsi kuota.

CREATE TABLE public.ai_usage (
    user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
    usage_date DATE NOT NULL DEFAULT CURRENT_DATE,
    request_count INTEGER NOT NULL DEFAULT 0 CHECK (request_count >= 0),
    PRIMARY KEY (user_id, usage_date)
);

-- RLS aktif tanpa policy: anon dan authenticated tidak bisa membaca atau menulis.
ALTER TABLE public.ai_usage ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ai_usage FROM anon, authenticated;

-- Menambah hitungan secara atomik. Mengembalikan FALSE bila batas hari ini sudah tercapai.
CREATE OR REPLACE FUNCTION public.consume_ai_quota(p_user_id UUID, p_limit INTEGER)
RETURNS BOOLEAN
LANGUAGE sql
SECURITY DEFINER
SET search_path = ''
AS $$
    WITH counted AS (
        INSERT INTO public.ai_usage AS usage (user_id, usage_date, request_count)
        VALUES (p_user_id, CURRENT_DATE, 1)
        ON CONFLICT (user_id, usage_date)
        DO UPDATE SET request_count = usage.request_count + 1
        WHERE usage.request_count < p_limit
        RETURNING 1
    )
    SELECT p_limit > 0 AND EXISTS (SELECT 1 FROM counted);
$$;

REVOKE ALL ON FUNCTION public.consume_ai_quota(UUID, INTEGER) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.consume_ai_quota(UUID, INTEGER) TO service_role;
