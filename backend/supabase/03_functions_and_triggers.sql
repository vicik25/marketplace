-- ============================================================================
-- LapakKita - 03_functions_and_triggers.sql
-- Fungsi helper RLS, trigger integritas & auth, serta seluruh RPC atomik
-- ============================================================================

SET search_path TO public, extensions;

-- ----------------------------------------------------------------------------
-- 1. Helper Keamanan & Role
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = auth.uid() AND role = 'admin'
  );
$$;

CREATE OR REPLACE FUNCTION public.my_store_id()
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
  SELECT id FROM public.stores WHERE owner_id = auth.uid() LIMIT 1;
$$;

-- ----------------------------------------------------------------------------
-- 2. Trigger Umum (updated_at, auth.users -> profiles, guard, rating)
-- ----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_profiles_updated_at ON public.profiles;
CREATE TRIGGER trg_profiles_updated_at BEFORE UPDATE ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_venues_updated_at ON public.venues;
CREATE TRIGGER trg_venues_updated_at BEFORE UPDATE ON public.venues
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_stores_updated_at ON public.stores;
CREATE TRIGGER trg_stores_updated_at BEFORE UPDATE ON public.stores
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_store_secrets_updated_at ON public.store_secrets;
CREATE TRIGGER trg_store_secrets_updated_at BEFORE UPDATE ON public.store_secrets
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_products_updated_at ON public.products;
CREATE TRIGGER trg_products_updated_at BEFORE UPDATE ON public.products
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_product_costs_updated_at ON public.product_costs;
CREATE TRIGGER trg_product_costs_updated_at BEFORE UPDATE ON public.product_costs
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_table_bookings_updated_at ON public.table_bookings;
CREATE TRIGGER trg_table_bookings_updated_at BEFORE UPDATE ON public.table_bookings
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_orders_updated_at ON public.orders;
CREATE TRIGGER trg_orders_updated_at BEFORE UPDATE ON public.orders
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_payments_updated_at ON public.payments;
CREATE TRIGGER trg_payments_updated_at BEFORE UPDATE ON public.payments
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_expenses_updated_at ON public.expenses;
CREATE TRIGGER trg_expenses_updated_at BEFORE UPDATE ON public.expenses
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- Otomatis membuat baris profiles saat user mendaftar di auth.users (tanpa OTP)
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, extensions
AS $$
DECLARE
  v_nama text;
  v_no_wa text;
BEGIN
  v_nama := COALESCE(NULLIF(trim(NEW.raw_user_meta_data ->> 'nama'), ''), 'Pengguna LapakKita');
  v_no_wa := public.normalize_wa_number(
    COALESCE(
      NULLIF(NEW.raw_user_meta_data ->> 'no_wa', ''),
      NULLIF(NEW.phone, ''),
      split_part(COALESCE(NEW.email, ''), '@', 1)
    )
  );

  IF v_no_wa IS NULL OR v_no_wa !~ '^62[0-9]{8,13}$' THEN
    RAISE EXCEPTION 'Nomor WhatsApp tidak valid untuk pembuatan profil (harus format 62...)';
  END IF;

  INSERT INTO public.profiles (id, nama, no_wa, role)
  VALUES (NEW.id, v_nama, v_no_wa, 'customer')
  ON CONFLICT (id) DO NOTHING;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_new_user();

-- Mencegah pengguna mengubah kolom role secara langsung
CREATE OR REPLACE FUNCTION public.guard_profile_role_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
BEGIN
  IF NEW.role IS DISTINCT FROM OLD.role THEN
    IF current_user NOT IN ('postgres', 'service_role', 'supabase_auth_admin')
       AND NOT public.is_admin() THEN
      RAISE EXCEPTION 'Tidak diizinkan mengubah peran akun secara langsung';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_profiles_guard_role ON public.profiles;
CREATE TRIGGER trg_profiles_guard_role
  BEFORE UPDATE ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.guard_profile_role_change();

-- Menjaga integritas kolom moderasi, rating, dan mode toko pada stores
CREATE OR REPLACE FUNCTION public.guard_store_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_is_privileged boolean;
BEGIN
  v_is_privileged := (
    current_user IN ('postgres', 'service_role')
    OR public.is_admin()
  );

  IF TG_OP = 'INSERT' THEN
    IF NOT v_is_privileged THEN
      NEW.rating_avg := 0.00;
      NEW.rating_count := 0;
      NEW.alasan_tolak := NULL;
      NEW.verified_by := NULL;
      NEW.verified_at := NULL;
      NEW.status_verifikasi := CASE WHEN NEW.mode_toko = 'private' THEN 'approved' ELSE 'pending' END;
    END IF;
    RETURN NEW;
  END IF;

  IF TG_OP = 'UPDATE' THEN
    IF NOT v_is_privileged THEN
      NEW.owner_id := OLD.owner_id;
      NEW.rating_avg := OLD.rating_avg;
      NEW.rating_count := OLD.rating_count;

      IF NEW.mode_toko = 'private' THEN
        NEW.status_verifikasi := 'approved';
        NEW.alasan_tolak := NULL;
      ELSIF OLD.mode_toko = 'private' AND NEW.mode_toko = 'public' THEN
        NEW.status_verifikasi := 'pending';
        NEW.alasan_tolak := NULL;
        NEW.verified_by := NULL;
        NEW.verified_at := NULL;
      ELSIF OLD.status_verifikasi = 'rejected' AND NEW.mode_toko = 'public' THEN
        -- Pemilik memperbaiki profil setelah ditolak -> masuk antrean ulang
        NEW.status_verifikasi := 'pending';
        NEW.alasan_tolak := NULL;
        NEW.verified_by := NULL;
        NEW.verified_at := NULL;
      ELSE
        NEW.status_verifikasi := OLD.status_verifikasi;
        NEW.alasan_tolak := OLD.alasan_tolak;
        NEW.verified_by := OLD.verified_by;
        NEW.verified_at := OLD.verified_at;
      END IF;
    ELSE
      IF NEW.status_verifikasi IS DISTINCT FROM OLD.status_verifikasi
         AND NEW.status_verifikasi IN ('approved', 'rejected')
         AND auth.uid() IS NOT NULL THEN
        NEW.verified_by := COALESCE(NEW.verified_by, auth.uid());
        NEW.verified_at := COALESCE(NEW.verified_at, now());
      END IF;
    END IF;
    RETURN NEW;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_stores_guard ON public.stores;
CREATE TRIGGER trg_stores_guard
  BEFORE INSERT OR UPDATE ON public.stores
  FOR EACH ROW EXECUTE FUNCTION public.guard_store_fields();

-- Sinkronisasi store_id pada product_costs agar selalu cocok dengan products.store_id
CREATE OR REPLACE FUNCTION public.sync_product_cost_store()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  v_store_id uuid;
BEGIN
  SELECT store_id INTO v_store_id FROM public.products WHERE id = NEW.product_id;
  IF v_store_id IS NULL THEN
    RAISE EXCEPTION 'Produk tidak ditemukan';
  END IF;
  NEW.store_id := v_store_id;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_product_costs_sync_store ON public.product_costs;
CREATE TRIGGER trg_product_costs_sync_store
  BEFORE INSERT OR UPDATE ON public.product_costs
  FOR EACH ROW EXECUTE FUNCTION public.sync_product_cost_store();

-- Validasi kelayakan ulasan: hanya pesanan completed milik pelanggan sendiri
CREATE OR REPLACE FUNCTION public.validate_review_insert()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_order public.orders%ROWTYPE;
BEGIN
  SELECT * INTO v_order FROM public.orders WHERE id = NEW.order_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pesanan tidak ditemukan';
  END IF;

  IF v_order.customer_id IS DISTINCT FROM NEW.customer_id THEN
    RAISE EXCEPTION 'Anda hanya dapat mengulas pesanan Anda sendiri';
  END IF;

  IF v_order.store_id IS DISTINCT FROM NEW.store_id THEN
    RAISE EXCEPTION 'Toko ulasan tidak sesuai dengan pesanan';
  END IF;

  IF v_order.status_pesanan <> 'completed' THEN
    RAISE EXCEPTION 'Ulasan hanya dapat diberikan setelah pesanan selesai';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_reviews_validate ON public.reviews;
CREATE TRIGGER trg_reviews_validate
  BEFORE INSERT ON public.reviews
  FOR EACH ROW EXECUTE FUNCTION public.validate_review_insert();

-- Trigger pembaruan rating_avg & rating_count di tabel stores
CREATE OR REPLACE FUNCTION public.recalc_store_rating()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_store_id uuid;
BEGIN
  IF TG_OP IN ('INSERT', 'UPDATE') THEN
    v_store_id := NEW.store_id;
    UPDATE public.stores s
    SET
      rating_count = sub.cnt,
      rating_avg = sub.avg_rating
    FROM (
      SELECT
        COUNT(*)::integer AS cnt,
        COALESCE(ROUND(AVG(rating)::numeric, 2), 0.00) AS avg_rating
      FROM public.reviews
      WHERE store_id = v_store_id AND disembunyikan = false
    ) sub
    WHERE s.id = v_store_id;
  END IF;

  IF TG_OP = 'DELETE' OR (TG_OP = 'UPDATE' AND OLD.store_id IS DISTINCT FROM NEW.store_id) THEN
    v_store_id := OLD.store_id;
    UPDATE public.stores s
    SET
      rating_count = sub.cnt,
      rating_avg = sub.avg_rating
    FROM (
      SELECT
        COUNT(*)::integer AS cnt,
        COALESCE(ROUND(AVG(rating)::numeric, 2), 0.00) AS avg_rating
      FROM public.reviews
      WHERE store_id = v_store_id AND disembunyikan = false
    ) sub
    WHERE s.id = v_store_id;
  END IF;

  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_reviews_recalc_rating ON public.reviews;
CREATE TRIGGER trg_reviews_recalc_rating
  AFTER INSERT OR UPDATE OR DELETE ON public.reviews
  FOR EACH ROW EXECUTE FUNCTION public.recalc_store_rating();

-- ----------------------------------------------------------------------------
-- 3. Fungsi RPC Atomik Utama
-- ----------------------------------------------------------------------------

-- 3.1 register_owner: mendaftarkan profil pemilik + membuat toko dalam 1 transaksi
CREATE OR REPLACE FUNCTION public.register_owner(
  p_nama text,
  p_no_wa text,
  p_store_data jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_wa text;
  v_store_nama text;
  v_base_slug text;
  v_slug text;
  v_suffix integer := 0;
  v_mode text;
  v_status text;
  v_store public.stores%ROWTYPE;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Autentikasi diperlukan';
  END IF;

  v_wa := public.normalize_wa_number(p_no_wa);
  IF v_wa IS NULL OR v_wa !~ '^62[0-9]{8,13}$' THEN
    RAISE EXCEPTION 'Nomor WhatsApp tidak valid';
  END IF;

  IF EXISTS (SELECT 1 FROM public.stores WHERE owner_id = v_uid) THEN
    RAISE EXCEPTION 'Akun ini sudah memiliki toko';
  END IF;

  v_store_nama := trim(COALESCE(p_store_data ->> 'nama', ''));
  IF v_store_nama = '' THEN
    RAISE EXCEPTION 'Nama toko wajib diisi';
  END IF;

  v_base_slug := NULLIF(trim(COALESCE(p_store_data ->> 'slug', '')), '');
  IF v_base_slug IS NULL THEN
    v_base_slug := regexp_replace(lower(v_store_nama), '[^a-z0-9]+', '-', 'g');
    v_base_slug := trim(both '-' FROM v_base_slug);
  END IF;
  IF v_base_slug = '' THEN
    v_base_slug := 'toko';
  END IF;

  v_slug := v_base_slug;
  WHILE EXISTS (SELECT 1 FROM public.stores WHERE slug = v_slug) LOOP
    v_suffix := v_suffix + 1;
    v_slug := v_base_slug || '-' || v_suffix::text;
  END LOOP;

  v_mode := COALESCE(NULLIF(p_store_data ->> 'mode_toko', ''), 'public');
  IF v_mode NOT IN ('public', 'private') THEN
    RAISE EXCEPTION 'Mode toko harus public atau private';
  END IF;
  v_status := CASE WHEN v_mode = 'private' THEN 'approved' ELSE 'pending' END;

  -- Sinkronkan profil & naikkan role menjadi owner
  INSERT INTO public.profiles (id, nama, no_wa, role)
  VALUES (v_uid, trim(p_nama), v_wa, 'owner')
  ON CONFLICT (id) DO UPDATE
  SET
    nama = EXCLUDED.nama,
    no_wa = EXCLUDED.no_wa,
    role = CASE WHEN public.profiles.role = 'admin' THEN 'admin' ELSE 'owner' END;

  INSERT INTO public.stores (
    owner_id,
    venue_id,
    slug,
    nama,
    kategori,
    deskripsi,
    alamat,
    area,
    maps_url,
    logo_url,
    foto_url,
    jam_buka,
    mode_toko,
    status_verifikasi,
    pakai_nomor_meja,
    durasi_meja_menit,
    metode_aktif,
    preorder_min_jam
  )
  VALUES (
    v_uid,
    NULLIF(p_store_data ->> 'venue_id', '')::uuid,
    v_slug,
    v_store_nama,
    p_store_data ->> 'kategori',
    trim(COALESCE(p_store_data ->> 'deskripsi', '')),
    trim(COALESCE(p_store_data ->> 'alamat', '')),
    trim(COALESCE(p_store_data ->> 'area', '')),
    trim(COALESCE(p_store_data ->> 'maps_url', '')),
    trim(COALESCE(p_store_data ->> 'logo_url', '')),
    NULLIF(trim(COALESCE(p_store_data ->> 'foto_url', '')), ''),
    COALESCE(
      p_store_data -> 'jam_buka',
      '{
        "0": {"open": "09:00", "close": "21:00", "closed": false},
        "1": {"open": "09:00", "close": "21:00", "closed": false},
        "2": {"open": "09:00", "close": "21:00", "closed": false},
        "3": {"open": "09:00", "close": "21:00", "closed": false},
        "4": {"open": "09:00", "close": "21:00", "closed": false},
        "5": {"open": "09:00", "close": "21:00", "closed": false},
        "6": {"open": "09:00", "close": "21:00", "closed": false}
      }'::jsonb
    ),
    v_mode,
    v_status,
    COALESCE((p_store_data ->> 'pakai_nomor_meja')::boolean, false),
    COALESCE((p_store_data ->> 'durasi_meja_menit')::integer, 90),
    COALESCE(
      p_store_data -> 'metode_aktif',
      '{"take_away": true, "dine_in": true, "pre_order": false, "bayar_kasir": true}'::jsonb
    ),
    COALESCE((p_store_data ->> 'preorder_min_jam')::integer, 24)
  )
  RETURNING * INTO v_store;

  RETURN to_jsonb(v_store);
END;
$$;

-- 3.2 set_store_pin: menyimpan hash PIN Mode Kasir (4-6 digit) di store_secrets
CREATE OR REPLACE FUNCTION public.set_store_pin(
  p_store_id uuid,
  p_pin text
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Autentikasi diperlukan';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.stores WHERE id = p_store_id AND owner_id = v_uid
  ) THEN
    RAISE EXCEPTION 'Anda tidak memiliki akses ke toko ini';
  END IF;

  IF p_pin IS NULL OR p_pin !~ '^[0-9]{4,6}$' THEN
    RAISE EXCEPTION 'PIN harus berupa 4 sampai 6 digit angka';
  END IF;

  INSERT INTO public.store_secrets (store_id, pin_hash)
  VALUES (p_store_id, crypt(p_pin, gen_salt('bf')))
  ON CONFLICT (store_id) DO UPDATE
  SET pin_hash = EXCLUDED.pin_hash, updated_at = now();

  RETURN true;
END;
$$;

-- 3.3 verify_store_pin: memverifikasi PIN tanpa mengekspos hash ke frontend
CREATE OR REPLACE FUNCTION public.verify_store_pin(
  p_store_id uuid,
  p_pin text
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_hash text;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Autentikasi diperlukan';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.stores WHERE id = p_store_id AND owner_id = v_uid
  ) THEN
    RAISE EXCEPTION 'Anda tidak memiliki akses ke toko ini';
  END IF;

  SELECT pin_hash INTO v_hash
  FROM public.store_secrets
  WHERE store_id = p_store_id;

  IF v_hash IS NULL OR p_pin IS NULL THEN
    RETURN false;
  END IF;

  RETURN (v_hash = crypt(p_pin, v_hash));
END;
$$;

-- 3.4 create_order: checkout online atomik (validasi toko, meja, stok, snapshot)
CREATE OR REPLACE FUNCTION public.create_order(
  p_store_id uuid,
  p_items jsonb,
  p_mode_layanan text,
  p_payment_channel text,
  p_waktu_ambil timestamptz DEFAULT NULL,
  p_table_id uuid DEFAULT NULL,
  p_booking_id uuid DEFAULT NULL,
  p_catatan text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_profile public.profiles%ROWTYPE;
  v_store public.stores%ROWTYPE;
  v_booking_id uuid := NULL;
  v_table public.store_tables%ROWTYPE;
  v_waktu_mulai timestamptz;
  v_waktu_selesai timestamptz;
  v_has_tables boolean := false;
  v_order_id uuid;
  v_kode text;
  v_total bigint := 0;
  v_item record;
  v_prod_nama text;
  v_prod_harga bigint;
  v_prod_hpp bigint;
  v_order_item_id uuid;
  v_payment_method text;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Pelanggan harus masuk terlebih dahulu';
  END IF;

  SELECT * INTO v_profile FROM public.profiles WHERE id = v_uid;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Profil pelanggan tidak ditemukan';
  END IF;

  SELECT * INTO v_store FROM public.stores WHERE id = p_store_id FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Toko tidak ditemukan';
  END IF;

  IF v_store.mode_toko <> 'public' OR v_store.status_verifikasi <> 'approved' THEN
    RAISE EXCEPTION 'Toko tidak menerima pesanan online saat ini';
  END IF;

  IF p_mode_layanan NOT IN ('dine_in', 'take_away', 'pre_order') THEN
    RAISE EXCEPTION 'Mode layanan tidak valid';
  END IF;

  IF NOT COALESCE((v_store.metode_aktif ->> p_mode_layanan)::boolean, false) THEN
    RAISE EXCEPTION 'Mode layanan % tidak diaktifkan oleh toko', p_mode_layanan;
  END IF;

  IF p_payment_channel NOT IN ('online', 'cash') THEN
    RAISE EXCEPTION 'Jalur pembayaran tidak valid';
  END IF;

  IF p_payment_channel = 'cash'
     AND NOT COALESCE((v_store.metode_aktif ->> 'bayar_kasir')::boolean, false) THEN
    RAISE EXCEPTION 'Pembayaran di kasir tidak tersedia di toko ini';
  END IF;

  -- Validasi jam buka (zona Asia/Jakarta) & waktu ambil
  IF p_mode_layanan = 'pre_order' THEN
    IF p_waktu_ambil IS NULL THEN
      RAISE EXCEPTION 'Tanggal dan jam pengambilan wajib diisi untuk pre-order';
    END IF;
    IF p_waktu_ambil < (now() + make_interval(hours => v_store.preorder_min_jam)) THEN
      RAISE EXCEPTION 'Pre-order minimal % jam sebelum pengambilan', v_store.preorder_min_jam;
    END IF;
    IF NOT public.is_store_open(v_store.jam_buka, p_waktu_ambil) THEN
      RAISE EXCEPTION 'Toko tutup pada jam pengambilan yang dipilih';
    END IF;
  ELSIF p_mode_layanan = 'take_away' THEN
    IF p_waktu_ambil IS NULL THEN
      RAISE EXCEPTION 'Jam ambil wajib dipilih untuk take away';
    END IF;
    IF NOT public.is_store_open(v_store.jam_buka, now()) THEN
      RAISE EXCEPTION 'Toko sedang tutup saat ini';
    END IF;
    IF NOT public.is_store_open(v_store.jam_buka, p_waktu_ambil) THEN
      RAISE EXCEPTION 'Jam ambil berada di luar jam buka toko';
    END IF;
  ELSE -- dine_in
    IF p_waktu_ambil IS NULL THEN
      IF NOT public.is_store_open(v_store.jam_buka, now()) THEN
        RAISE EXCEPTION 'Toko sedang tutup saat ini';
      END IF;
    ELSE
      IF p_waktu_ambil < (now() - interval '5 minutes') THEN
        RAISE EXCEPTION 'Jam kedatangan tidak boleh di masa lalu';
      END IF;
      IF NOT public.is_store_open(v_store.jam_buka, p_waktu_ambil) THEN
        RAISE EXCEPTION 'Jam kedatangan berada di luar jam buka toko';
      END IF;
    END IF;
  END IF;

  IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'Keranjang pesanan tidak boleh kosong';
  END IF;

  -- Penanganan meja untuk dine_in
  IF p_mode_layanan = 'dine_in' THEN
    v_has_tables := (v_store.pakai_nomor_meja OR v_store.venue_id IS NOT NULL);

    IF v_has_tables THEN
      IF p_booking_id IS NOT NULL THEN
        SELECT tb.id INTO v_booking_id
        FROM public.table_bookings tb
        JOIN public.store_tables st ON st.id = tb.table_id
        WHERE tb.id = p_booking_id
          AND tb.customer_id = v_uid
          AND tb.status = 'active'
          AND (
            st.store_id = v_store.id
            OR (v_store.venue_id IS NOT NULL AND st.venue_id = v_store.venue_id)
          );

        IF v_booking_id IS NULL THEN
          RAISE EXCEPTION 'Booking meja aktif tidak ditemukan atau tidak valid untuk toko ini';
        END IF;
      ELSIF p_table_id IS NOT NULL THEN
        SELECT * INTO v_table
        FROM public.store_tables
        WHERE id = p_table_id
          AND aktif = true
          AND (
            store_id = v_store.id
            OR (v_store.venue_id IS NOT NULL AND venue_id = v_store.venue_id)
          );

        IF NOT FOUND THEN
          RAISE EXCEPTION 'Meja tidak tersedia untuk toko atau foodcourt ini';
        END IF;

        v_waktu_mulai := COALESCE(p_waktu_ambil, now());
        v_waktu_selesai := v_waktu_mulai + make_interval(mins => v_store.durasi_meja_menit);

        INSERT INTO public.table_bookings (table_id, customer_id, waktu_mulai, waktu_selesai, status)
        VALUES (v_table.id, v_uid, v_waktu_mulai, v_waktu_selesai, 'active')
        RETURNING id INTO v_booking_id;
      ELSE
        -- Jika foodcourt memang punya meja atau toko memakai nomor meja, wajib pilih meja/booking
        IF EXISTS (
          SELECT 1 FROM public.store_tables
          WHERE aktif = true
            AND (store_id = v_store.id OR (v_store.venue_id IS NOT NULL AND venue_id = v_store.venue_id))
        ) THEN
          RAISE EXCEPTION 'Silakan pilih nomor meja untuk pesanan dine-in';
        END IF;
      END IF;
    END IF;
  END IF;

  -- Buat header order sementara dengan total 0, akan diupdate setelah hitung item
  v_kode := public.generate_order_code();
  INSERT INTO public.orders (
    kode, store_id, customer_id, booking_id, sumber, mode_layanan,
    waktu_ambil, nama_pelanggan, no_wa_pelanggan, catatan,
    status_pesanan, status_bayar, total
  )
  VALUES (
    v_kode, p_store_id, v_uid, v_booking_id, 'online', p_mode_layanan,
    p_waktu_ambil, v_profile.nama, v_profile.no_wa, NULLIF(trim(COALESCE(p_catatan, '')), ''),
    'placed', 'unpaid', 0
  )
  RETURNING id INTO v_order_id;

  -- Kurangi stok secara atomik (diurutkan per product_id untuk mencegah deadlock)
  FOR v_item IN
    SELECT
      (elem ->> 'product_id')::uuid AS product_id,
      SUM((elem ->> 'qty')::integer)::integer AS qty
    FROM jsonb_array_elements(p_items) AS elem
    GROUP BY (elem ->> 'product_id')::uuid
    ORDER BY (elem ->> 'product_id')::uuid
  LOOP
    IF v_item.qty IS NULL OR v_item.qty <= 0 THEN
      RAISE EXCEPTION 'Jumlah item harus lebih dari 0';
    END IF;

    UPDATE public.products
    SET stok = stok - v_item.qty
    WHERE id = v_item.product_id
      AND store_id = p_store_id
      AND aktif = true
      AND stok >= v_item.qty
    RETURNING nama, harga INTO v_prod_nama, v_prod_harga;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Stok produk % tidak mencukupi atau menu tidak aktif', v_item.product_id;
    END IF;

    SELECT COALESCE(hpp, 0) INTO v_prod_hpp
    FROM public.product_costs
    WHERE product_id = v_item.product_id;

    v_prod_hpp := COALESCE(v_prod_hpp, 0);

    INSERT INTO public.order_items (order_id, product_id, nama_snapshot, harga_snapshot, qty)
    VALUES (v_order_id, v_item.product_id, v_prod_nama, v_prod_harga, v_item.qty)
    RETURNING id INTO v_order_item_id;

    INSERT INTO public.order_item_costs (order_item_id, store_id, hpp_snapshot)
    VALUES (v_order_item_id, p_store_id, v_prod_hpp);

    v_total := v_total + (v_prod_harga * v_item.qty);
  END LOOP;

  UPDATE public.orders SET total = v_total WHERE id = v_order_id;

  v_payment_method := CASE WHEN p_payment_channel = 'online' THEN 'online' ELSE 'tunai' END;
  INSERT INTO public.payments (order_id, metode, nominal, status)
  VALUES (v_order_id, v_payment_method, v_total, 'unpaid');

  RETURN jsonb_build_object(
    'order_id', v_order_id,
    'kode', v_kode,
    'total', v_total,
    'booking_id', v_booking_id,
    'status_pesanan', 'placed',
    'status_bayar', 'unpaid'
  );
END;
$$;

-- 3.5 create_pos_order: transaksi langsung di Mode Kasir (completed + paid)
CREATE OR REPLACE FUNCTION public.create_pos_order(
  p_store_id uuid,
  p_items jsonb,
  p_mode_layanan text DEFAULT 'dine_in',
  p_metode_bayar text DEFAULT 'tunai',
  p_uang_diterima bigint DEFAULT NULL,
  p_table_id uuid DEFAULT NULL,
  p_nama_pelanggan text DEFAULT 'Pelanggan Kasir',
  p_catatan text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_store public.stores%ROWTYPE;
  v_order_id uuid;
  v_kode text;
  v_total bigint := 0;
  v_kembalian bigint := 0;
  v_booking_id uuid := NULL;
  v_item record;
  v_prod_nama text;
  v_prod_harga bigint;
  v_prod_hpp bigint;
  v_order_item_id uuid;
  v_cust_name text;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Autentikasi diperlukan';
  END IF;

  SELECT * INTO v_store FROM public.stores WHERE id = p_store_id FOR SHARE;
  IF NOT FOUND OR v_store.owner_id <> v_uid THEN
    RAISE EXCEPTION 'Anda tidak memiliki akses POS untuk toko ini';
  END IF;

  IF p_mode_layanan NOT IN ('dine_in', 'take_away', 'pre_order') THEN
    RAISE EXCEPTION 'Mode layanan tidak valid';
  END IF;

  IF p_metode_bayar NOT IN ('tunai', 'qris') THEN
    RAISE EXCEPTION 'Metode bayar POS harus tunai atau qris';
  END IF;

  IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'Daftar item POS tidak boleh kosong';
  END IF;

  IF p_table_id IS NOT NULL AND p_mode_layanan = 'dine_in' THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.store_tables
      WHERE id = p_table_id
        AND aktif = true
        AND (store_id = p_store_id OR (v_store.venue_id IS NOT NULL AND venue_id = v_store.venue_id))
    ) THEN
      RAISE EXCEPTION 'Meja tidak valid untuk toko ini';
    END IF;

    INSERT INTO public.table_bookings (table_id, customer_id, waktu_mulai, waktu_selesai, status)
    VALUES (p_table_id, v_uid, now(), now() + make_interval(mins => v_store.durasi_meja_menit), 'active')
    RETURNING id INTO v_booking_id;
  END IF;

  v_cust_name := COALESCE(NULLIF(trim(COALESCE(p_nama_pelanggan, '')), ''), 'Pelanggan Kasir');
  v_kode := public.generate_order_code();

  INSERT INTO public.orders (
    kode, store_id, customer_id, booking_id, sumber, mode_layanan,
    nama_pelanggan, catatan, status_pesanan, status_bayar, total
  )
  VALUES (
    v_kode, p_store_id, NULL, v_booking_id, 'pos', p_mode_layanan,
    v_cust_name, NULLIF(trim(COALESCE(p_catatan, '')), ''), 'completed', 'paid', 0
  )
  RETURNING id INTO v_order_id;

  FOR v_item IN
    SELECT
      (elem ->> 'product_id')::uuid AS product_id,
      SUM((elem ->> 'qty')::integer)::integer AS qty
    FROM jsonb_array_elements(p_items) AS elem
    GROUP BY (elem ->> 'product_id')::uuid
    ORDER BY (elem ->> 'product_id')::uuid
  LOOP
    IF v_item.qty IS NULL OR v_item.qty <= 0 THEN
      RAISE EXCEPTION 'Jumlah item harus lebih dari 0';
    END IF;

    UPDATE public.products
    SET stok = stok - v_item.qty
    WHERE id = v_item.product_id
      AND store_id = p_store_id
      AND aktif = true
      AND stok >= v_item.qty
    RETURNING nama, harga INTO v_prod_nama, v_prod_harga;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Stok produk % tidak mencukupi atau menu tidak aktif', v_item.product_id;
    END IF;

    SELECT COALESCE(hpp, 0) INTO v_prod_hpp
    FROM public.product_costs
    WHERE product_id = v_item.product_id;

    v_prod_hpp := COALESCE(v_prod_hpp, 0);

    INSERT INTO public.order_items (order_id, product_id, nama_snapshot, harga_snapshot, qty)
    VALUES (v_order_id, v_item.product_id, v_prod_nama, v_prod_harga, v_item.qty)
    RETURNING id INTO v_order_item_id;

    INSERT INTO public.order_item_costs (order_item_id, store_id, hpp_snapshot)
    VALUES (v_order_item_id, p_store_id, v_prod_hpp);

    v_total := v_total + (v_prod_harga * v_item.qty);
  END LOOP;

  IF p_metode_bayar = 'tunai' THEN
    IF p_uang_diterima IS NULL OR p_uang_diterima < v_total THEN
      RAISE EXCEPTION 'Uang diterima kurang dari total transaksi (Rp%)', v_total;
    END IF;
    v_kembalian := p_uang_diterima - v_total;
  ELSE
    p_uang_diterima := v_total;
    v_kembalian := 0;
  END IF;

  UPDATE public.orders SET total = v_total WHERE id = v_order_id;

  INSERT INTO public.payments (
    order_id, metode, nominal, uang_diterima, kembalian, status, paid_at
  )
  VALUES (
    v_order_id, p_metode_bayar, v_total, p_uang_diterima, v_kembalian, 'paid', now()
  );

  RETURN jsonb_build_object(
    'order_id', v_order_id,
    'kode', v_kode,
    'total', v_total,
    'uang_diterima', p_uang_diterima,
    'kembalian', v_kembalian,
    'booking_id', v_booking_id,
    'status_pesanan', 'completed',
    'status_bayar', 'paid'
  );
END;
$$;

-- 3.6 update_order_status: transisi status satu langkah + kembalikan stok & lepas meja
CREATE OR REPLACE FUNCTION public.update_order_status(
  p_order_id uuid,
  p_next_status text,
  p_alasan_tolak text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_order public.orders%ROWTYPE;
  v_is_owner boolean := false;
  v_is_customer boolean := false;
  v_valid boolean := false;
  v_item record;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Autentikasi diperlukan';
  END IF;

  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pesanan tidak ditemukan';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.stores WHERE id = v_order.store_id AND owner_id = v_uid
  ) INTO v_is_owner;
  v_is_customer := (v_order.customer_id IS NOT NULL AND v_order.customer_id = v_uid);

  IF NOT v_is_owner AND NOT (v_is_customer AND p_next_status = 'cancelled' AND v_order.status_pesanan = 'placed') THEN
    RAISE EXCEPTION 'Anda tidak berwenang mengubah status pesanan ini';
  END IF;

  IF v_order.status_pesanan = 'placed' AND p_next_status IN ('confirmed', 'rejected', 'cancelled') THEN
    v_valid := true;
  ELSIF v_order.status_pesanan = 'confirmed' AND p_next_status = 'preparing' THEN
    v_valid := true;
  ELSIF v_order.status_pesanan = 'preparing' AND p_next_status = 'ready' THEN
    v_valid := true;
  ELSIF v_order.status_pesanan = 'ready' AND p_next_status = 'completed' THEN
    v_valid := true;
  END IF;

  IF NOT v_valid THEN
    RAISE EXCEPTION 'Transisi status dari % ke % tidak diizinkan', v_order.status_pesanan, p_next_status;
  END IF;

  IF p_next_status = 'rejected' AND NULLIF(trim(COALESCE(p_alasan_tolak, '')), '') IS NULL THEN
    RAISE EXCEPTION 'Alasan penolakan wajib diisi';
  END IF;

  UPDATE public.orders
  SET
    status_pesanan = p_next_status,
    alasan_tolak = CASE
      WHEN p_next_status IN ('rejected', 'cancelled') THEN NULLIF(trim(COALESCE(p_alasan_tolak, '')), '')
      ELSE alasan_tolak
    END
  WHERE id = p_order_id
  RETURNING * INTO v_order;

  -- Jika ditolak / dibatalkan, kembalikan stok & lepas meja (jika tidak dipakai pesanan aktif lain)
  IF p_next_status IN ('rejected', 'cancelled') THEN
    FOR v_item IN
      SELECT product_id, qty FROM public.order_items WHERE order_id = p_order_id
    LOOP
      UPDATE public.products
      SET stok = stok + v_item.qty
      WHERE id = v_item.product_id;
    END LOOP;

    IF v_order.booking_id IS NOT NULL THEN
      IF NOT EXISTS (
        SELECT 1 FROM public.orders
        WHERE booking_id = v_order.booking_id
          AND id <> p_order_id
          AND status_pesanan NOT IN ('rejected', 'cancelled', 'completed')
      ) THEN
        UPDATE public.table_bookings
        SET status = 'cancelled'
        WHERE id = v_order.booking_id AND status = 'active';
      END IF;
    END IF;
  END IF;

  RETURN to_jsonb(v_order);
END;
$$;

-- 3.7 get_report: laporan real-time (hanya completed + paid, zona Asia/Jakarta)
CREATE OR REPLACE FUNCTION public.get_report(
  p_store_id uuid,
  p_start_date date,
  p_end_date date,
  p_sumber text DEFAULT 'all'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_omzet bigint := 0;
  v_hpp bigint := 0;
  v_trx integer := 0;
  v_expenses bigint := 0;
  v_daily jsonb;
  v_hourly jsonb;
  v_top_products jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Autentikasi diperlukan';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.stores WHERE id = p_store_id AND owner_id = v_uid
  ) THEN
    RAISE EXCEPTION 'Anda tidak memiliki akses ke laporan toko ini';
  END IF;

  p_sumber := COALESCE(NULLIF(trim(p_sumber), ''), 'all');
  IF p_sumber NOT IN ('all', 'online', 'pos') THEN
    RAISE EXCEPTION 'Filter sumber harus all, online, atau pos';
  END IF;

  -- Ringkasan omzet, HPP, dan jumlah transaksi
  SELECT
    COALESCE(SUM(o.total), 0)::bigint,
    COUNT(o.id)::integer
  INTO v_omzet, v_trx
  FROM public.orders o
  WHERE o.store_id = p_store_id
    AND o.status_pesanan = 'completed'
    AND o.status_bayar = 'paid'
    AND (p_sumber = 'all' OR o.sumber = p_sumber)
    AND (o.created_at AT TIME ZONE 'Asia/Jakarta')::date BETWEEN p_start_date AND p_end_date;

  SELECT
    COALESCE(SUM(oic.hpp_snapshot * oi.qty), 0)::bigint
  INTO v_hpp
  FROM public.orders o
  JOIN public.order_items oi ON oi.order_id = o.id
  LEFT JOIN public.order_item_costs oic ON oic.order_item_id = oi.id
  WHERE o.store_id = p_store_id
    AND o.status_pesanan = 'completed'
    AND o.status_bayar = 'paid'
    AND (p_sumber = 'all' OR o.sumber = p_sumber)
    AND (o.created_at AT TIME ZONE 'Asia/Jakarta')::date BETWEEN p_start_date AND p_end_date;

  SELECT COALESCE(SUM(nominal), 0)::bigint
  INTO v_expenses
  FROM public.expenses
  WHERE store_id = p_store_id
    AND tanggal BETWEEN p_start_date AND p_end_date;

  -- Deret harian (dipecah online vs pos)
  SELECT COALESCE(jsonb_agg(row_to_json(d) ORDER BY d.tanggal), '[]'::jsonb)
  INTO v_daily
  FROM (
    SELECT
      gs::date AS tanggal,
      COALESCE(SUM(CASE WHEN o.sumber = 'online' THEN o.total ELSE 0 END), 0)::bigint AS omzet_online,
      COALESCE(SUM(CASE WHEN o.sumber = 'pos' THEN o.total ELSE 0 END), 0)::bigint AS omzet_pos,
      COALESCE(SUM(o.total), 0)::bigint AS total_omzet,
      COUNT(o.id)::integer AS transaksi
    FROM generate_series(p_start_date, p_end_date, interval '1 day') AS gs
    LEFT JOIN public.orders o
      ON o.store_id = p_store_id
      AND o.status_pesanan = 'completed'
      AND o.status_bayar = 'paid'
      AND (p_sumber = 'all' OR o.sumber = p_sumber)
      AND (o.created_at AT TIME ZONE 'Asia/Jakarta')::date = gs::date
    GROUP BY gs::date
  ) d;

  -- Jam ramai (0..23 Asia/Jakarta)
  SELECT COALESCE(jsonb_agg(row_to_json(h) ORDER BY h.jam), '[]'::jsonb)
  INTO v_hourly
  FROM (
    SELECT
      EXTRACT(HOUR FROM (o.created_at AT TIME ZONE 'Asia/Jakarta'))::integer AS jam,
      COUNT(o.id)::integer AS transaksi,
      COALESCE(SUM(o.total), 0)::bigint AS omzet
    FROM public.orders o
    WHERE o.store_id = p_store_id
      AND o.status_pesanan = 'completed'
      AND o.status_bayar = 'paid'
      AND (p_sumber = 'all' OR o.sumber = p_sumber)
      AND (o.created_at AT TIME ZONE 'Asia/Jakarta')::date BETWEEN p_start_date AND p_end_date
    GROUP BY 1
  ) h;

  -- Produk terlaris (menggunakan snapshot nama, harga, dan HPP)
  SELECT COALESCE(jsonb_agg(row_to_json(p)), '[]'::jsonb)
  INTO v_top_products
  FROM (
    SELECT
      oi.product_id,
      MAX(oi.nama_snapshot) AS nama,
      SUM(oi.qty)::integer AS terjual,
      SUM(oi.subtotal)::bigint AS omzet,
      SUM(COALESCE(oic.hpp_snapshot, 0) * oi.qty)::bigint AS total_hpp,
      CASE
        WHEN SUM(oi.subtotal) > 0 THEN
          ROUND(((SUM(oi.subtotal) - SUM(COALESCE(oic.hpp_snapshot, 0) * oi.qty))::numeric / SUM(oi.subtotal)::numeric) * 100, 1)
        ELSE 0
      END AS margin_persen
    FROM public.orders o
    JOIN public.order_items oi ON oi.order_id = o.id
    LEFT JOIN public.order_item_costs oic ON oic.order_item_id = oi.id
    WHERE o.store_id = p_store_id
      AND o.status_pesanan = 'completed'
      AND o.status_bayar = 'paid'
      AND (p_sumber = 'all' OR o.sumber = p_sumber)
      AND (o.created_at AT TIME ZONE 'Asia/Jakarta')::date BETWEEN p_start_date AND p_end_date
    GROUP BY oi.product_id
    ORDER BY terjual DESC, omzet DESC
    LIMIT 20
  ) p;

  RETURN jsonb_build_object(
    'summary', jsonb_build_object(
      'omzet', v_omzet,
      'hpp', v_hpp,
      'laba_kotor', (v_omzet - v_hpp),
      'biaya_operasional', v_expenses,
      'estimasi_laba_bersih', (v_omzet - v_hpp - v_expenses),
      'jumlah_transaksi', v_trx
    ),
    'daily_series', v_daily,
    'hourly_series', v_hourly,
    'top_products', v_top_products
  );
END;
$$;

-- ----------------------------------------------------------------------------
-- 4. RPC Pendukung (Ketersediaan Meja, Bayar Kasir, Webhook Payment Gateway)
-- ----------------------------------------------------------------------------

-- Mengambil daftar meja & ketersediaan tanpa membuka data booking milik pelanggan lain
CREATE OR REPLACE FUNCTION public.get_available_tables(
  p_store_id uuid,
  p_waktu_mulai timestamptz DEFAULT now()
)
RETURNS TABLE (
  table_id uuid,
  nomor integer,
  kapasitas integer,
  sumber_meja text,
  tersedia boolean
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_store public.stores%ROWTYPE;
  v_waktu_selesai timestamptz;
  v_range tstzrange;
BEGIN
  SELECT * INTO v_store FROM public.stores WHERE id = p_store_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Toko tidak ditemukan';
  END IF;

  v_waktu_selesai := p_waktu_mulai + make_interval(mins => v_store.durasi_meja_menit);
  v_range := tstzrange(p_waktu_mulai, v_waktu_selesai, '[)');

  RETURN QUERY
  SELECT
    st.id AS table_id,
    st.nomor,
    st.kapasitas,
    CASE WHEN st.venue_id IS NOT NULL THEN 'foodcourt' ELSE 'toko' END AS sumber_meja,
    NOT EXISTS (
      SELECT 1 FROM public.table_bookings tb
      WHERE tb.table_id = st.id
        AND tb.status = 'active'
        AND tb.waktu_rentang && v_range
    ) AS tersedia
  FROM public.store_tables st
  WHERE st.aktif = true
    AND (
      (v_store.venue_id IS NOT NULL AND st.venue_id = v_store.venue_id)
      OR (v_store.venue_id IS NULL AND v_store.pakai_nomor_meja = true AND st.store_id = v_store.id)
    )
  ORDER BY st.nomor ASC;
END;
$$;

-- Pemilik menandai pesanan "bayar di kasir" menjadi lunas
CREATE OR REPLACE FUNCTION public.mark_cash_payment_paid(
  p_order_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_order public.orders%ROWTYPE;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Autentikasi diperlukan';
  END IF;

  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pesanan tidak ditemukan';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.stores WHERE id = v_order.store_id AND owner_id = v_uid
  ) THEN
    RAISE EXCEPTION 'Anda tidak memiliki akses untuk toko ini';
  END IF;

  IF v_order.status_bayar = 'paid' THEN
    RETURN to_jsonb(v_order);
  END IF;

  UPDATE public.orders
  SET status_bayar = 'paid'
  WHERE id = p_order_id
  RETURNING * INTO v_order;

  UPDATE public.payments
  SET status = 'paid', paid_at = now()
  WHERE order_id = p_order_id AND status = 'unpaid';

  RETURN to_jsonb(v_order);
END;
$$;

-- Dipanggil Edge Function (service_role) saat webhook payment gateway sandbox masuk
CREATE OR REPLACE FUNCTION public.handle_payment_gateway_webhook(
  p_order_id uuid,
  p_gateway_ref text,
  p_new_status text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_order public.orders%ROWTYPE;
  v_item record;
BEGIN
  IF current_user NOT IN ('postgres', 'service_role') THEN
    RAISE EXCEPTION 'Hanya layanan server yang dapat memanggil webhook pembayaran';
  END IF;

  IF p_new_status NOT IN ('paid', 'failed', 'expired') THEN
    RAISE EXCEPTION 'Status gateway tidak valid';
  END IF;

  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pesanan tidak ditemukan';
  END IF;

  IF v_order.status_bayar = p_new_status THEN
    RETURN to_jsonb(v_order);
  END IF;

  UPDATE public.payments
  SET
    status = p_new_status,
    gateway_ref = COALESCE(p_gateway_ref, gateway_ref),
    paid_at = CASE WHEN p_new_status = 'paid' THEN now() ELSE paid_at END
  WHERE order_id = p_order_id;

  IF p_new_status = 'paid' THEN
    UPDATE public.orders SET status_bayar = 'paid' WHERE id = p_order_id RETURNING * INTO v_order;
  ELSE
    -- Pembayaran gagal / kedaluwarsa: batalkan pesanan, kembalikan stok, lepas meja
    UPDATE public.orders
    SET
      status_bayar = p_new_status,
      status_pesanan = CASE
        WHEN status_pesanan IN ('placed', 'confirmed') THEN 'cancelled'
        ELSE status_pesanan
      END,
      alasan_tolak = COALESCE(alasan_tolak, 'Pembayaran ' || p_new_status)
    WHERE id = p_order_id
    RETURNING * INTO v_order;

    IF v_order.status_pesanan = 'cancelled' THEN
      FOR v_item IN SELECT product_id, qty FROM public.order_items WHERE order_id = p_order_id LOOP
        UPDATE public.products SET stok = stok + v_item.qty WHERE id = v_item.product_id;
      END LOOP;

      IF v_order.booking_id IS NOT NULL THEN
        IF NOT EXISTS (
          SELECT 1 FROM public.orders
          WHERE booking_id = v_order.booking_id
            AND id <> p_order_id
            AND status_pesanan NOT IN ('rejected', 'cancelled', 'completed')
        ) THEN
          UPDATE public.table_bookings SET status = 'cancelled' WHERE id = v_order.booking_id AND status = 'active';
        END IF;
      END IF;
    END IF;
  END IF;

  RETURN to_jsonb(v_order);
END;
$$;
