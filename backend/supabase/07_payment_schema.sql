-- ============================================================================
-- LapakKita - 07_payment_schema.sql                          [REVISI RANCANGAN]
-- Skema data untuk pembayaran manual, metode bayar toko, dan nomor antrean.
--
-- Bagian rancangan : 2 (Pembayaran, Metode pembayaran toko, Antrean), 5.1, 5.4
-- Isi file         : HANYA perubahan struktur (kolom, constraint, tabel, RLS).
--                    Logika/fungsi ada di 08, 09, 10.
-- Bergantung pada  : 01-06 sudah dijalankan.
-- Aman dijalankan ulang (idempotent).
-- ============================================================================

SET search_path TO public, extensions;

-- ----------------------------------------------------------------------------
-- A. stores.metode_bayar_aktif  [BARU]
--    Toko memilih sendiri metode bayar: tunai, qris, transfer.
--    Default hanya tunai (rancangan bagian 2: "default hanya Tunai di kasir").
--    Menggantikan flag lama metode_aktif.bayar_kasir (flag lama tidak dipakai
--    lagi oleh create_order, tetapi dibiarkan agar data lama tidak rusak).
-- ----------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public' AND table_name = 'stores'
      AND column_name = 'metode_bayar_aktif'
  ) THEN
    ALTER TABLE public.stores
      ADD COLUMN metode_bayar_aktif jsonb NOT NULL
      DEFAULT '{"tunai": true, "qris": false, "transfer": false}'::jsonb;

    -- Satu kali: toko lama mewarisi pengaturan bayar_kasir, QRIS/transfer mati
    UPDATE public.stores
    SET metode_bayar_aktif = jsonb_build_object(
      'tunai', COALESCE((metode_aktif ->> 'bayar_kasir')::boolean, true),
      'qris', false,
      'transfer', false
    );
  END IF;
END;
$$;

ALTER TABLE public.stores DROP CONSTRAINT IF EXISTS chk_stores_metode_bayar_aktif;
ALTER TABLE public.stores ADD CONSTRAINT chk_stores_metode_bayar_aktif
  CHECK (jsonb_typeof(metode_bayar_aktif) = 'object');

-- ----------------------------------------------------------------------------
-- B. orders: status bayar baru + nomor antrean harian  [REVISI dari 02]
-- ----------------------------------------------------------------------------
-- B1. status_bayar ditambah 'waiting_confirmation' (bukti sudah diunggah)
ALTER TABLE public.orders DROP CONSTRAINT IF EXISTS orders_status_bayar_check;
ALTER TABLE public.orders ADD CONSTRAINT orders_status_bayar_check
  CHECK (status_bayar IN ('unpaid', 'waiting_confirmation', 'paid', 'failed', 'expired'));

-- B2. nomor antrean urut harian per toko (hari mengikuti zona Asia/Jakarta)
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS tanggal_antrean date;
ALTER TABLE public.orders ADD COLUMN IF NOT EXISTS nomor_antrean integer
  CHECK (nomor_antrean IS NULL OR nomor_antrean > 0);

-- Satu nomor antrean hanya boleh dipakai sekali per toko per hari
CREATE UNIQUE INDEX IF NOT EXISTS uq_orders_antrean
  ON public.orders (store_id, tanggal_antrean, nomor_antrean)
  WHERE nomor_antrean IS NOT NULL;

-- Isi nomor antrean untuk pesanan online yang sudah ada (mis. data dummy)
WITH numbered AS (
  SELECT
    id,
    (created_at AT TIME ZONE 'Asia/Jakarta')::date AS tgl,
    row_number() OVER (
      PARTITION BY store_id, (created_at AT TIME ZONE 'Asia/Jakarta')::date
      ORDER BY created_at, id
    )::integer AS rn
  FROM public.orders
  WHERE sumber = 'online' AND nomor_antrean IS NULL
)
UPDATE public.orders o
SET tanggal_antrean = n.tgl, nomor_antrean = n.rn
FROM numbered n
WHERE o.id = n.id;

-- ----------------------------------------------------------------------------
-- C. payments: metode transfer, bukti bayar, jejak konfirmasi  [REVISI dari 02]
-- ----------------------------------------------------------------------------
ALTER TABLE public.payments DROP CONSTRAINT IF EXISTS payments_metode_check;
ALTER TABLE public.payments ADD CONSTRAINT payments_metode_check
  CHECK (metode IN ('online', 'tunai', 'qris', 'transfer'));  -- 'online' = cadangan gateway (nanti)

ALTER TABLE public.payments DROP CONSTRAINT IF EXISTS payments_status_check;
ALTER TABLE public.payments ADD CONSTRAINT payments_status_check
  CHECK (status IN ('unpaid', 'waiting_confirmation', 'paid', 'failed', 'expired'));

-- bukti_path = PATH objek di bucket privat (bukan URL; baca lewat signed URL)
ALTER TABLE public.payments ADD COLUMN IF NOT EXISTS bukti_path text;
ALTER TABLE public.payments ADD COLUMN IF NOT EXISTS bukti_diunggah_at timestamptz;
ALTER TABLE public.payments ADD COLUMN IF NOT EXISTS dikonfirmasi_oleh uuid
  REFERENCES public.profiles(id) ON DELETE SET NULL;
ALTER TABLE public.payments ADD COLUMN IF NOT EXISTS dikonfirmasi_at timestamptz;
ALTER TABLE public.payments ADD COLUMN IF NOT EXISTS alasan_bukti_ditolak text;

-- ----------------------------------------------------------------------------
-- D. store_payment_info  [TABEL BARU]  (QRIS dan rekening toko)
--    Dipisah dari stores karena hanya boleh dibaca pemilik dan pelanggan yang
--    sudah punya pesanan di toko itu (rancangan 5.1 dan 5.4).
-- ----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.store_payment_info (
  store_id uuid PRIMARY KEY REFERENCES public.stores(id) ON DELETE CASCADE,
  qris_url text,
  nama_merchant text,
  bank text,
  no_rekening text CHECK (no_rekening IS NULL OR no_rekening ~ '^[0-9]{5,25}$'),
  atas_nama text,
  updated_at timestamptz NOT NULL DEFAULT now()
);

DROP TRIGGER IF EXISTS trg_store_payment_info_updated_at ON public.store_payment_info;
CREATE TRIGGER trg_store_payment_info_updated_at BEFORE UPDATE ON public.store_payment_info
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

ALTER TABLE public.store_payment_info ENABLE ROW LEVEL SECURITY;

-- Pemilik: kelola miliknya
DROP POLICY IF EXISTS "store_payment_info_owner_all" ON public.store_payment_info;
CREATE POLICY "store_payment_info_owner_all"
  ON public.store_payment_info FOR ALL
  TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.stores s
            WHERE s.id = store_payment_info.store_id AND s.owner_id = auth.uid())
  )
  WITH CHECK (
    EXISTS (SELECT 1 FROM public.stores s
            WHERE s.id = store_payment_info.store_id AND s.owner_id = auth.uid())
  );

-- Pelanggan: baca hanya bila punya pesanan di toko itu. Pengunjung/admin: tidak.
DROP POLICY IF EXISTS "store_payment_info_customer_select" ON public.store_payment_info;
CREATE POLICY "store_payment_info_customer_select"
  ON public.store_payment_info FOR SELECT
  TO authenticated
  USING (
    EXISTS (SELECT 1 FROM public.orders o
            WHERE o.store_id = store_payment_info.store_id
              AND o.customer_id = auth.uid())
  );
