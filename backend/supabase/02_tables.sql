-- ============================================================================
-- LapakKita - 02_tables.sql
-- Skema lengkap 16 tabel inti beserta constraint, foreign key, dan index
-- ============================================================================

SET search_path TO public, extensions;

-- 1. profiles (sinkron 1:1 dengan auth.users)
CREATE TABLE IF NOT EXISTS public.profiles (
  id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  nama text NOT NULL CHECK (char_length(trim(nama)) > 0),
  no_wa text NOT NULL UNIQUE CHECK (no_wa ~ '^62[0-9]{8,13}$'),
  role text NOT NULL DEFAULT 'customer' CHECK (role IN ('customer', 'owner', 'admin')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- 2. venues (foodcourt / pujasera, dikelola admin)
CREATE TABLE IF NOT EXISTS public.venues (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  nama text NOT NULL CHECK (char_length(trim(nama)) > 0),
  slug text NOT NULL UNIQUE CHECK (slug ~ '^[a-z0-9]+(?:-[a-z0-9]+)*$'),
  alamat text NOT NULL CHECK (char_length(trim(alamat)) > 0),
  area text NOT NULL CHECK (char_length(trim(area)) > 0),
  maps_url text NOT NULL CHECK (public.is_valid_gmaps_url(maps_url)),
  logo_url text NOT NULL CHECK (char_length(trim(logo_url)) > 0),
  foto_url text,
  jam_buka jsonb NOT NULL DEFAULT '{
    "0": {"open": "09:00", "close": "21:00", "closed": false},
    "1": {"open": "09:00", "close": "21:00", "closed": false},
    "2": {"open": "09:00", "close": "21:00", "closed": false},
    "3": {"open": "09:00", "close": "21:00", "closed": false},
    "4": {"open": "09:00", "close": "21:00", "closed": false},
    "5": {"open": "09:00", "close": "21:00", "closed": false},
    "6": {"open": "09:00", "close": "21:00", "closed": false}
  }'::jsonb,
  created_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- 3. stores (1 pemilik = 1 toko)
CREATE TABLE IF NOT EXISTS public.stores (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id uuid NOT NULL UNIQUE REFERENCES public.profiles(id) ON DELETE CASCADE,
  venue_id uuid REFERENCES public.venues(id) ON DELETE SET NULL,
  slug text NOT NULL UNIQUE CHECK (slug ~ '^[a-z0-9]+(?:-[a-z0-9]+)*$'),
  nama text NOT NULL CHECK (char_length(trim(nama)) > 0),
  kategori text NOT NULL CHECK (kategori IN ('makanan_berat', 'kopi_minuman', 'jajanan_kue')),
  deskripsi text NOT NULL CHECK (char_length(trim(deskripsi)) > 0 AND char_length(deskripsi) <= 300),
  alamat text NOT NULL CHECK (char_length(trim(alamat)) > 0),
  area text NOT NULL CHECK (char_length(trim(area)) > 0),
  maps_url text NOT NULL CHECK (public.is_valid_gmaps_url(maps_url)),
  lat double precision,
  lng double precision,
  logo_url text NOT NULL CHECK (char_length(trim(logo_url)) > 0),
  foto_url text,
  jam_buka jsonb NOT NULL DEFAULT '{
    "0": {"open": "09:00", "close": "21:00", "closed": false},
    "1": {"open": "09:00", "close": "21:00", "closed": false},
    "2": {"open": "09:00", "close": "21:00", "closed": false},
    "3": {"open": "09:00", "close": "21:00", "closed": false},
    "4": {"open": "09:00", "close": "21:00", "closed": false},
    "5": {"open": "09:00", "close": "21:00", "closed": false},
    "6": {"open": "09:00", "close": "21:00", "closed": false}
  }'::jsonb,
  mode_toko text NOT NULL DEFAULT 'public' CHECK (mode_toko IN ('public', 'private')),
  status_verifikasi text NOT NULL DEFAULT 'pending' CHECK (status_verifikasi IN ('pending', 'approved', 'rejected')),
  alasan_tolak text,
  verified_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  verified_at timestamptz,
  pakai_nomor_meja boolean NOT NULL DEFAULT false,
  durasi_meja_menit integer NOT NULL DEFAULT 90 CHECK (durasi_meja_menit > 0),
  metode_aktif jsonb NOT NULL DEFAULT '{"take_away": true, "dine_in": true, "pre_order": false, "bayar_kasir": true}'::jsonb,
  preorder_min_jam integer NOT NULL DEFAULT 24 CHECK (preorder_min_jam >= 0),
  rating_avg numeric(3,2) NOT NULL DEFAULT 0.00,
  rating_count integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- 4. store_secrets (terpisah untuk keamanan RLS per baris: menyimpan hash PIN kasir)
CREATE TABLE IF NOT EXISTS public.store_secrets (
  store_id uuid PRIMARY KEY REFERENCES public.stores(id) ON DELETE CASCADE,
  pin_hash text NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- 5. products (menu kuliner per toko)
CREATE TABLE IF NOT EXISTS public.products (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE CASCADE,
  nama text NOT NULL CHECK (char_length(trim(nama)) > 0),
  kategori text NOT NULL CHECK (char_length(trim(kategori)) > 0),
  harga bigint NOT NULL CHECK (harga >= 0),
  stok integer NOT NULL DEFAULT 0 CHECK (stok >= 0),
  ambang_stok integer NOT NULL DEFAULT 5 CHECK (ambang_stok >= 0),
  foto_url text NOT NULL CHECK (char_length(trim(foto_url)) > 0),
  aktif boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- 6. product_costs (terpisah untuk keamanan RLS per baris: HPP tidak pernah terbaca pelanggan/admin)
CREATE TABLE IF NOT EXISTS public.product_costs (
  product_id uuid PRIMARY KEY REFERENCES public.products(id) ON DELETE CASCADE,
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE CASCADE,
  hpp bigint NOT NULL DEFAULT 0 CHECK (hpp >= 0),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- 7. store_tables (meja milik satu toko ATAU satu foodcourt - aturan XOR)
CREATE TABLE IF NOT EXISTS public.store_tables (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid REFERENCES public.stores(id) ON DELETE CASCADE,
  venue_id uuid REFERENCES public.venues(id) ON DELETE CASCADE,
  nomor integer NOT NULL CHECK (nomor > 0),
  kapasitas integer NOT NULL DEFAULT 4 CHECK (kapasitas > 0),
  aktif boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT chk_store_tables_xor CHECK (num_nonnulls(store_id, venue_id) = 1)
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_store_tables_store_nomor
  ON public.store_tables (store_id, nomor)
  WHERE store_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS uq_store_tables_venue_nomor
  ON public.store_tables (venue_id, nomor)
  WHERE venue_id IS NOT NULL;

-- 8. table_bookings (anti-bentrok waktu berbasis GiST exclusion constraint)
CREATE TABLE IF NOT EXISTS public.table_bookings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  table_id uuid NOT NULL REFERENCES public.store_tables(id) ON DELETE CASCADE,
  customer_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  waktu_mulai timestamptz NOT NULL,
  waktu_selesai timestamptz NOT NULL,
  waktu_rentang tstzrange GENERATED ALWAYS AS (tstzrange(waktu_mulai, waktu_selesai, '[)')) STORED,
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'completed', 'cancelled', 'expired')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT chk_table_booking_range CHECK (waktu_selesai > waktu_mulai),
  CONSTRAINT excl_table_booking_overlap EXCLUDE USING gist (
    table_id WITH =,
    waktu_rentang WITH &&
  ) WHERE (status = 'active')
);

-- 9. orders (satu tabel terpadu untuk pesanan online dan kasir/POS)
CREATE TABLE IF NOT EXISTS public.orders (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  kode text NOT NULL UNIQUE DEFAULT public.generate_order_code(),
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE RESTRICT,
  customer_id uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  booking_id uuid REFERENCES public.table_bookings(id) ON DELETE SET NULL,
  sumber text NOT NULL CHECK (sumber IN ('online', 'pos')),
  mode_layanan text NOT NULL CHECK (mode_layanan IN ('dine_in', 'take_away', 'pre_order')),
  waktu_ambil timestamptz,
  nama_pelanggan text NOT NULL CHECK (char_length(trim(nama_pelanggan)) > 0),
  no_wa_pelanggan text,
  catatan text CHECK (catatan IS NULL OR char_length(catatan) <= 200),
  status_pesanan text NOT NULL DEFAULT 'placed' CHECK (
    status_pesanan IN ('placed', 'confirmed', 'preparing', 'ready', 'completed', 'rejected', 'cancelled')
  ),
  status_bayar text NOT NULL DEFAULT 'unpaid' CHECK (
    status_bayar IN ('unpaid', 'paid', 'failed', 'expired')
  ),
  alasan_tolak text,
  total bigint NOT NULL CHECK (total >= 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- 10. order_items (snapshot nama & harga saat transaksi)
CREATE TABLE IF NOT EXISTS public.order_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id uuid NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
  product_id uuid NOT NULL REFERENCES public.products(id) ON DELETE RESTRICT,
  nama_snapshot text NOT NULL CHECK (char_length(trim(nama_snapshot)) > 0),
  harga_snapshot bigint NOT NULL CHECK (harga_snapshot >= 0),
  qty integer NOT NULL CHECK (qty > 0),
  subtotal bigint GENERATED ALWAYS AS (harga_snapshot * qty) STORED
);

-- 11. order_item_costs (snapshot HPP saat transaksi, terpisah untuk RLS pemilik)
CREATE TABLE IF NOT EXISTS public.order_item_costs (
  order_item_id uuid PRIMARY KEY REFERENCES public.order_items(id) ON DELETE CASCADE,
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE CASCADE,
  hpp_snapshot bigint NOT NULL DEFAULT 0 CHECK (hpp_snapshot >= 0)
);

-- 12. payments
CREATE TABLE IF NOT EXISTS public.payments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id uuid NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
  metode text NOT NULL CHECK (metode IN ('online', 'tunai', 'qris')),
  nominal bigint NOT NULL CHECK (nominal >= 0),
  uang_diterima bigint CHECK (uang_diterima IS NULL OR uang_diterima >= 0),
  kembalian bigint CHECK (kembalian IS NULL OR kembalian >= 0),
  status text NOT NULL DEFAULT 'unpaid' CHECK (status IN ('unpaid', 'paid', 'failed', 'expired')),
  gateway_ref text UNIQUE,
  paid_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- 13. reviews (1 ulasan per pesanan selesai)
CREATE TABLE IF NOT EXISTS public.reviews (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id uuid NOT NULL UNIQUE REFERENCES public.orders(id) ON DELETE CASCADE,
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE CASCADE,
  customer_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  rating smallint NOT NULL CHECK (rating BETWEEN 1 AND 5),
  komentar text,
  disembunyikan boolean NOT NULL DEFAULT false,
  moderated_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  moderated_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- 14. expenses (biaya operasional toko untuk hitung estimasi laba bersih)
CREATE TABLE IF NOT EXISTS public.expenses (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  store_id uuid NOT NULL REFERENCES public.stores(id) ON DELETE CASCADE,
  nama text NOT NULL CHECK (char_length(trim(nama)) > 0),
  nominal bigint NOT NULL CHECK (nominal >= 0),
  tanggal date NOT NULL DEFAULT CURRENT_DATE,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- 15. push_tokens (token perangkat FCM)
CREATE TABLE IF NOT EXISTS public.push_tokens (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  token text NOT NULL UNIQUE CHECK (char_length(trim(token)) > 0),
  platform text NOT NULL CHECK (platform IN ('web', 'android', 'ios')),
  last_seen_at timestamptz NOT NULL DEFAULT now(),
  created_at timestamptz NOT NULL DEFAULT now()
);

-- 16. notifications (riwayat notifikasi dalam aplikasi)
CREATE TABLE IF NOT EXISTS public.notifications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  order_id uuid REFERENCES public.orders(id) ON DELETE SET NULL,
  judul text NOT NULL CHECK (char_length(trim(judul)) > 0),
  isi text NOT NULL CHECK (char_length(trim(isi)) > 0),
  sudah_dibaca boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- Index pendukung query utama
CREATE INDEX IF NOT EXISTS idx_stores_marketplace ON public.stores (mode_toko, status_verifikasi, kategori, rating_avg DESC);
CREATE INDEX IF NOT EXISTS idx_stores_venue ON public.stores (venue_id) WHERE venue_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_products_store_aktif ON public.products (store_id, aktif);
CREATE INDEX IF NOT EXISTS idx_orders_store_created ON public.orders (store_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_orders_store_status ON public.orders (store_id, status_pesanan, status_bayar);
CREATE INDEX IF NOT EXISTS idx_orders_customer_created ON public.orders (customer_id, created_at DESC) WHERE customer_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_orders_booking ON public.orders (booking_id) WHERE booking_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_order_items_order ON public.order_items (order_id);
CREATE INDEX IF NOT EXISTS idx_payments_order ON public.payments (order_id);
CREATE INDEX IF NOT EXISTS idx_reviews_store_visible ON public.reviews (store_id, created_at DESC) WHERE disembunyikan = false;
CREATE INDEX IF NOT EXISTS idx_expenses_store_tanggal ON public.expenses (store_id, tanggal DESC);
CREATE INDEX IF NOT EXISTS idx_notifications_user_unread ON public.notifications (user_id, sudah_dibaca, created_at DESC);
