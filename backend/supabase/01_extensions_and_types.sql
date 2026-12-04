-- ============================================================================
-- LapakKita - 01_extensions_and_types.sql
-- Ekstensi database, sequence, dan fungsi utilitas dasar
-- ============================================================================

CREATE SCHEMA IF NOT EXISTS extensions;
SET search_path TO public, extensions;

-- Ekstensi wajib
CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- Sequence untuk kode pesanan unik (LK-0001, LK-0002, dst.)
CREATE SEQUENCE IF NOT EXISTS public.order_code_seq START WITH 1 INCREMENT BY 1;

-- Normalisasi nomor WhatsApp ke format 62...
CREATE OR REPLACE FUNCTION public.normalize_wa_number(p_raw text)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
  v_digits text;
BEGIN
  IF p_raw IS NULL THEN
    RETURN NULL;
  END IF;

  v_digits := regexp_replace(p_raw, '[^0-9]', '', 'g');

  IF v_digits = '' THEN
    RETURN NULL;
  END IF;

  IF left(v_digits, 3) = '620' THEN
    v_digits := '62' || substr(v_digits, 4);
  ELSIF left(v_digits, 1) = '0' THEN
    v_digits := '62' || substr(v_digits, 2);
  ELSIF left(v_digits, 1) = '8' THEN
    v_digits := '62' || v_digits;
  END IF;

  RETURN v_digits;
END;
$$;

-- Validasi tautan HTTPS khusus domain Google Maps
CREATE OR REPLACE FUNCTION public.is_valid_gmaps_url(p_url text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT p_url IS NOT NULL
    AND p_url ~* '^https://((www\.)?google\.com/maps|maps\.google\.com|maps\.app\.goo\.gl|goo\.gl/maps)(/|\?|$)';
$$;

-- Generator kode pesanan: LK-0001, LK-0002, ...
CREATE OR REPLACE FUNCTION public.generate_order_code()
RETURNS text
LANGUAGE sql
VOLATILE
AS $$
  SELECT 'LK-' || lpad(nextval('public.order_code_seq')::text, 4, '0');
$$;

-- Cek apakah toko/venue sedang buka pada waktu tertentu (zona Asia/Jakarta)
-- Format standar jam_buka JSONB:
-- {
--   "0": {"open": "09:00", "close": "21:00", "closed": false}, // Minggu
--   "1": {"open": "09:00", "close": "21:00", "closed": false}, // Senin
--   ...
--   "6": {"open": "09:00", "close": "21:00", "closed": false}  // Sabtu
-- }
CREATE OR REPLACE FUNCTION public.is_store_open(
  p_jam_buka jsonb,
  p_at timestamptz DEFAULT now()
)
RETURNS boolean
LANGUAGE plpgsql
STABLE
AS $$
DECLARE
  v_local timestamp;
  v_dow text;
  v_day jsonb;
  v_open time;
  v_close time;
  v_cur time;
BEGIN
  IF p_jam_buka IS NULL OR jsonb_typeof(p_jam_buka) <> 'object' THEN
    RETURN false;
  END IF;

  v_local := p_at AT TIME ZONE 'Asia/Jakarta';
  v_dow := EXTRACT(DOW FROM v_local)::int::text; -- 0 = Minggu .. 6 = Sabtu
  v_day := p_jam_buka -> v_dow;

  IF v_day IS NULL OR jsonb_typeof(v_day) <> 'object' THEN
    RETURN false;
  END IF;

  IF COALESCE((v_day ->> 'closed')::boolean, false) THEN
    RETURN false;
  END IF;

  IF NULLIF(v_day ->> 'open', '') IS NULL OR NULLIF(v_day ->> 'close', '') IS NULL THEN
    RETURN false;
  END IF;

  v_open := (v_day ->> 'open')::time;
  v_close := (v_day ->> 'close')::time;
  v_cur := v_local::time;

  IF v_open <= v_close THEN
    RETURN v_cur >= v_open AND v_cur <= v_close;
  ELSE
    -- Mendukung jam operasional lewat tengah malam (mis. 18:00 - 02:00)
    RETURN v_cur >= v_open OR v_cur <= v_close;
  END IF;
END;
$$;
