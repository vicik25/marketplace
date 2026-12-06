-- ============================================================================
-- LapakKita - 08_payment_functions.sql                       [REVISI RANCANGAN]
-- Fungsi pembayaran manual: checkout, unggah bukti, konfirmasi, tolak bukti.
--
-- Bagian rancangan : 4.7 (Checkout), 4.8 (Riwayat), 4.11 (Pesanan masuk),
--                    5.3 (skenario "Pembayaran QRIS atau transfer", "Bayar tunai")
-- Bergantung pada  : 07_payment_schema.sql
--
-- Daftar isi (tiap fungsi diberi tanda siapa yang boleh memanggil):
--   1. next_queue_number        [BARU]    internal   - nomor antrean harian
--   2. create_order             [REVISI]  pelanggan  - checkout (dari 03)
--   3. submit_payment_proof     [BARU]    pelanggan  - unggah bukti bayar
--   4. confirm_payment          [BARU]    pemilik    - Konfirmasi lunas
--   5. reject_payment_proof     [BARU]    pemilik    - Tolak bukti + alasan
--   6. mark_cash_payment_paid   [REVISI]  pemilik    - nama lama, kini memanggil confirm_payment
--
-- handle_payment_gateway_webhook (dari 03) TIDAK diubah dan tidak dipakai pada
-- MVP: payment gateway ditunda ke pengembangan lanjutan (rancangan bagian 3).
-- ============================================================================

SET search_path TO public, extensions;

-- ----------------------------------------------------------------------------
-- 1. next_queue_number  [BARU]  (internal, dipanggil create_order)
--    Advisory lock per toko+hari membuat dua pesanan bersamaan tidak
--    mendapat nomor sama. Unique index uq_orders_antrean jadi pengaman kedua.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.next_queue_number(
  p_store_id uuid,
  p_tanggal date
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
BEGIN
  PERFORM pg_advisory_xact_lock(hashtextextended('antrean:' || p_store_id::text || ':' || p_tanggal::text, 0));

  RETURN COALESCE(
    (SELECT MAX(nomor_antrean) FROM public.orders
     WHERE store_id = p_store_id AND tanggal_antrean = p_tanggal),
    0
  ) + 1;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.next_queue_number(uuid, date) FROM PUBLIC, anon, authenticated;

-- ----------------------------------------------------------------------------
-- 2. create_order  [REVISI dari 03]
--    Perubahan ditandai [REVISI-08]. Selain itu isinya sama dengan 03:
--      - p_payment_channel kini: 'tunai' | 'qris' | 'transfer' ('cash' = 'tunai')
--      - metode harus diaktifkan toko (stores.metode_bayar_aktif)
--      - QRIS/transfer butuh data di store_payment_info
--      - pesanan mendapat nomor antrean harian
-- ----------------------------------------------------------------------------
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
  v_metode text;                                   -- [REVISI-08] metode bayar terpilih
  v_pay_info public.store_payment_info%ROWTYPE;    -- [REVISI-08] data QRIS/rekening toko
  v_tgl_antrean date;                              -- [REVISI-08]
  v_nomor_antrean integer;                         -- [REVISI-08]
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

  -- [REVISI-08] Metode bayar: tunai | qris | transfer, harus diaktifkan toko.
  -- 'cash' tetap diterima sebagai nama lama dari 'tunai'.
  v_metode := CASE WHEN p_payment_channel = 'cash' THEN 'tunai' ELSE p_payment_channel END;

  IF v_metode IS NULL OR v_metode NOT IN ('tunai', 'qris', 'transfer') THEN
    RAISE EXCEPTION 'Metode pembayaran tidak valid (pilih tunai, qris, atau transfer)';
  END IF;

  IF NOT COALESCE((v_store.metode_bayar_aktif ->> v_metode)::boolean, false) THEN
    RAISE EXCEPTION 'Metode pembayaran % tidak diaktifkan oleh toko ini', v_metode;
  END IF;

  IF v_metode IN ('qris', 'transfer') THEN
    SELECT * INTO v_pay_info FROM public.store_payment_info WHERE store_id = p_store_id;

    IF v_metode = 'qris' AND (NOT FOUND OR NULLIF(trim(COALESCE(v_pay_info.qris_url, '')), '') IS NULL) THEN
      RAISE EXCEPTION 'Toko belum mengunggah gambar QRIS';
    END IF;

    IF v_metode = 'transfer' AND (
         NOT FOUND
         OR NULLIF(trim(COALESCE(v_pay_info.bank, '')), '') IS NULL
         OR NULLIF(trim(COALESCE(v_pay_info.no_rekening, '')), '') IS NULL
         OR NULLIF(trim(COALESCE(v_pay_info.atas_nama, '')), '') IS NULL
       ) THEN
      RAISE EXCEPTION 'Toko belum melengkapi data rekening transfer';
    END IF;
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

  -- [REVISI-08] Nomor antrean harian per toko (hari Asia/Jakarta)
  v_tgl_antrean := (now() AT TIME ZONE 'Asia/Jakarta')::date;
  v_nomor_antrean := public.next_queue_number(p_store_id, v_tgl_antrean);

  INSERT INTO public.orders (
    kode, store_id, customer_id, booking_id, sumber, mode_layanan,
    waktu_ambil, nama_pelanggan, no_wa_pelanggan, catatan,
    status_pesanan, status_bayar, total,
    tanggal_antrean, nomor_antrean
  )
  VALUES (
    v_kode, p_store_id, v_uid, v_booking_id, 'online', p_mode_layanan,
    p_waktu_ambil, v_profile.nama, v_profile.no_wa, NULLIF(trim(COALESCE(p_catatan, '')), ''),
    'placed', 'unpaid', 0,
    v_tgl_antrean, v_nomor_antrean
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

  -- [REVISI-08] payments selalu dibuat unpaid; QRIS/transfer menunggu bukti dari pelanggan
  INSERT INTO public.payments (order_id, metode, nominal, status)
  VALUES (v_order_id, v_metode, v_total, 'unpaid');

  RETURN jsonb_build_object(
    'order_id', v_order_id,
    'kode', v_kode,
    'total', v_total,
    'booking_id', v_booking_id,
    'nomor_antrean', v_nomor_antrean,   -- [REVISI-08]
    'metode_bayar', v_metode,           -- [REVISI-08]
    'status_pesanan', 'placed',
    'status_bayar', 'unpaid'
  );
END;
$$;

-- ----------------------------------------------------------------------------
-- 3. submit_payment_proof  [BARU]  (pelanggan)
--    Dipanggil SETELAH file bukti diunggah ke bucket privat
--    lapakkita-payment-proofs dengan path "{order_id}/{nama-file}".
--    unpaid -> waiting_confirmation. Boleh diulang setelah bukti ditolak.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.submit_payment_proof(
  p_order_id uuid,
  p_bukti_path text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_order public.orders%ROWTYPE;
  v_pay public.payments%ROWTYPE;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Autentikasi diperlukan';
  END IF;

  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND OR v_order.customer_id IS DISTINCT FROM v_uid THEN
    RAISE EXCEPTION 'Pesanan tidak ditemukan';
  END IF;

  IF v_order.status_pesanan IN ('rejected', 'cancelled', 'completed') THEN
    RAISE EXCEPTION 'Pesanan ini sudah tidak aktif';
  END IF;

  SELECT * INTO v_pay FROM public.payments
  WHERE order_id = p_order_id ORDER BY created_at DESC LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Data pembayaran tidak ditemukan';
  END IF;

  IF v_pay.metode NOT IN ('qris', 'transfer') THEN
    RAISE EXCEPTION 'Pembayaran tunai di kasir tidak memerlukan bukti';
  END IF;

  IF v_order.status_bayar = 'paid' THEN
    RAISE EXCEPTION 'Pembayaran sudah lunas';
  END IF;

  IF v_order.status_bayar = 'waiting_confirmation' THEN
    RAISE EXCEPTION 'Bukti sudah dikirim, menunggu konfirmasi toko';
  END IF;

  IF v_order.status_bayar <> 'unpaid' THEN
    RAISE EXCEPTION 'Status pembayaran % tidak dapat menerima bukti', v_order.status_bayar;
  END IF;

  -- Path harus berada di folder pesanan ini (selaras dengan kebijakan storage 11)
  IF p_bukti_path IS NULL OR p_bukti_path NOT LIKE (p_order_id::text || '/%') THEN
    RAISE EXCEPTION 'Lokasi bukti bayar tidak valid';
  END IF;

  UPDATE public.payments
  SET status = 'waiting_confirmation',
      bukti_path = p_bukti_path,
      bukti_diunggah_at = now(),
      alasan_bukti_ditolak = NULL
  WHERE id = v_pay.id;

  UPDATE public.orders
  SET status_bayar = 'waiting_confirmation'
  WHERE id = p_order_id
  RETURNING * INTO v_order;

  RETURN to_jsonb(v_order);
END;
$$;

-- ----------------------------------------------------------------------------
-- 4. confirm_payment  [BARU]  (pemilik / kasir)
--    QRIS & transfer : hanya dari waiting_confirmation (bukti sudah ada)
--    Tunai           : dari unpaid (kasir menerima uang di tempat)
--    Tidak berlaku untuk pesanan yang sudah ditolak/dibatalkan.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.confirm_payment(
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
  v_pay public.payments%ROWTYPE;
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
    RETURN to_jsonb(v_order);  -- sudah lunas, aman dipanggil ulang
  END IF;

  IF v_order.status_pesanan IN ('rejected', 'cancelled') THEN
    RAISE EXCEPTION 'Pesanan sudah ditolak atau dibatalkan';
  END IF;

  SELECT * INTO v_pay FROM public.payments
  WHERE order_id = p_order_id ORDER BY created_at DESC LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Data pembayaran tidak ditemukan';
  END IF;

  IF v_pay.metode IN ('qris', 'transfer') THEN
    IF v_order.status_bayar <> 'waiting_confirmation' THEN
      RAISE EXCEPTION 'Belum ada bukti bayar dari pelanggan untuk dikonfirmasi';
    END IF;
  ELSE
    IF v_order.status_bayar <> 'unpaid' THEN
      RAISE EXCEPTION 'Status pembayaran % tidak dapat dilunasi', v_order.status_bayar;
    END IF;
  END IF;

  UPDATE public.payments
  SET status = 'paid',
      paid_at = now(),
      dikonfirmasi_oleh = v_uid,
      dikonfirmasi_at = now()
  WHERE id = v_pay.id;

  UPDATE public.orders
  SET status_bayar = 'paid'
  WHERE id = p_order_id
  RETURNING * INTO v_order;

  RETURN to_jsonb(v_order);
END;
$$;

-- ----------------------------------------------------------------------------
-- 5. reject_payment_proof  [BARU]  (pemilik / kasir)
--    waiting_confirmation -> unpaid, alasan disimpan. Pelanggan bisa
--    mengunggah ulang (rancangan 5.3).
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.reject_payment_proof(
  p_order_id uuid,
  p_alasan text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_order public.orders%ROWTYPE;
  v_alasan text := NULLIF(trim(COALESCE(p_alasan, '')), '');
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Autentikasi diperlukan';
  END IF;

  IF v_alasan IS NULL THEN
    RAISE EXCEPTION 'Alasan penolakan bukti wajib diisi';
  END IF;
  IF char_length(v_alasan) > 200 THEN
    RAISE EXCEPTION 'Alasan maksimal 200 karakter';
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

  IF v_order.status_bayar <> 'waiting_confirmation' THEN
    RAISE EXCEPTION 'Tidak ada bukti bayar yang menunggu konfirmasi';
  END IF;

  -- payments diubah lebih dulu: trigger notifikasi (10) membaca alasan dari sini
  UPDATE public.payments
  SET status = 'unpaid',
      alasan_bukti_ditolak = v_alasan
  WHERE order_id = p_order_id AND status = 'waiting_confirmation';

  UPDATE public.orders
  SET status_bayar = 'unpaid'
  WHERE id = p_order_id
  RETURNING * INTO v_order;

  RETURN to_jsonb(v_order);
END;
$$;

-- ----------------------------------------------------------------------------
-- 6. mark_cash_payment_paid  [REVISI dari 03]
--    Nama lama dipertahankan agar kode lama tidak patah. Kini hanya
--    meneruskan ke confirm_payment. Kode baru sebaiknya memanggil confirm_payment.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.mark_cash_payment_paid(
  p_order_id uuid
)
RETURNS jsonb
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
  SELECT public.confirm_payment(p_order_id);
$$;
