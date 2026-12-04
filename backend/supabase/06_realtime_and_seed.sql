-- ============================================================================
-- LapakKita - 06_realtime_and_seed.sql
-- Aktivasi publikasi Supabase Realtime & data dummy siap pakai tanpa error FK
-- Password seluruh akun dummy: password123 | PIN Kasir toko dummy: 1234
-- ============================================================================

SET search_path TO public, extensions;

-- ----------------------------------------------------------------------------
-- 1. Publikasi Supabase Realtime (orders & notifications)
-- ----------------------------------------------------------------------------
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    IF NOT EXISTS (
      SELECT 1 FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'orders'
    ) THEN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.orders;
    END IF;

    IF NOT EXISTS (
      SELECT 1 FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'notifications'
    ) THEN
      ALTER PUBLICATION supabase_realtime ADD TABLE public.notifications;
    END IF;
  END IF;
END;
$$;

-- ----------------------------------------------------------------------------
-- 2. Akun Dummy di auth.users + auth.identities -> sinkron ke profiles
-- ----------------------------------------------------------------------------
DO $$
DECLARE
  v_users jsonb := '[
    {"id":"00000000-0000-4000-8000-000000000001","nama":"Admin LapakKita","no_wa":"6281100000001","role":"admin"},
    {"id":"00000000-0000-4000-8000-000000000011","nama":"Pak Budi (Geprek Pesisir)","no_wa":"6281200000001","role":"owner"},
    {"id":"00000000-0000-4000-8000-000000000012","nama":"Mba Sinta (Kopi Senja)","no_wa":"6281200000002","role":"owner"},
    {"id":"00000000-0000-4000-8000-000000000013","nama":"Bu Rahmi (Kue Basah)","no_wa":"6281200000003","role":"owner"},
    {"id":"00000000-0000-4000-8000-000000000021","nama":"Rina Anggraini","no_wa":"6281300000001","role":"customer"},
    {"id":"00000000-0000-4000-8000-000000000022","nama":"Budi Santoso","no_wa":"6281300000002","role":"customer"}
  ]'::jsonb;
  v_u jsonb;
  v_uid uuid;
  v_email text;
  v_pw_hash text := crypt('password123', gen_salt('bf'));
BEGIN
  FOR v_u IN SELECT * FROM jsonb_array_elements(v_users)
  LOOP
    v_uid := (v_u ->> 'id')::uuid;
    v_email := (v_u ->> 'no_wa') || '@lapakkita.app';

    INSERT INTO auth.users (
      id,
      instance_id,
      aud,
      role,
      email,
      encrypted_password,
      email_confirmed_at,
      raw_app_meta_data,
      raw_user_meta_data,
      created_at,
      updated_at,
      confirmation_token,
      email_change,
      email_change_token_new,
      recovery_token
    )
    VALUES (
      v_uid,
      '00000000-0000-0000-0000-000000000000'::uuid,
      'authenticated',
      'authenticated',
      v_email,
      v_pw_hash,
      now(),
      '{"provider":"email","providers":["email"]}'::jsonb,
      jsonb_build_object('nama', v_u ->> 'nama', 'no_wa', v_u ->> 'no_wa'),
      now(),
      now(),
      '',
      '',
      '',
      ''
    )
    ON CONFLICT (id) DO NOTHING;

    INSERT INTO auth.identities (
      id,
      user_id,
      provider_id,
      identity_data,
      provider,
      last_sign_in_at,
      created_at,
      updated_at
    )
    VALUES (
      v_uid,
      v_uid,
      v_uid::text,
      jsonb_build_object(
        'sub', v_uid::text,
        'email', v_email,
        'email_verified', true,
        'phone_verified', false
      ),
      'email',
      now(),
      now(),
      now()
    )
    ON CONFLICT DO NOTHING;

    -- Pastikan peran pada profiles sesuai (trigger on_auth_user_created default ke 'customer')
    INSERT INTO public.profiles (id, nama, no_wa, role)
    VALUES (v_uid, v_u ->> 'nama', v_u ->> 'no_wa', v_u ->> 'role')
    ON CONFLICT (id) DO UPDATE
    SET
      nama = EXCLUDED.nama,
      no_wa = EXCLUDED.no_wa,
      role = EXCLUDED.role;
  END LOOP;
END;
$$;

-- ----------------------------------------------------------------------------
-- 3. Foodcourt (venues) & Meja Bersama
-- ----------------------------------------------------------------------------
INSERT INTO public.venues (id, nama, slug, alamat, area, maps_url, logo_url, foto_url, created_by)
VALUES (
  '10000000-0000-4000-8000-000000000001'::uuid,
  'Foodcourt Pesisir Plaza',
  'foodcourt-pesisir-plaza',
  'Jl. Pesisir No. 1, Kec. Cipatujah',
  'Cipatujah',
  'https://maps.app.goo.gl/foodcourtpesisir',
  'https://placehold.co/200x200/0f766e/ffffff?text=FP',
  'https://placehold.co/1200x400/134e4a/ffffff?text=Foodcourt+Pesisir+Plaza',
  '00000000-0000-4000-8000-000000000001'::uuid
)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.store_tables (id, store_id, venue_id, nomor, kapasitas, aktif)
SELECT
  ('11000000-0000-4000-8000-00000000000' || n::text)::uuid,
  NULL,
  '10000000-0000-4000-8000-000000000001'::uuid,
  n,
  4,
  true
FROM generate_series(1, 8) AS n
ON CONFLICT DO NOTHING;

-- ----------------------------------------------------------------------------
-- 4. Toko (stores), Secret PIN, dan Meja Toko Mandiri
-- ----------------------------------------------------------------------------
INSERT INTO public.stores (
  id, owner_id, venue_id, slug, nama, kategori, deskripsi, alamat, area,
  maps_url, logo_url, foto_url, mode_toko, status_verifikasi,
  verified_by, verified_at, pakai_nomor_meja, durasi_meja_menit, metode_aktif
)
VALUES
  (
    '20000000-0000-4000-8000-000000000001'::uuid,
    '00000000-0000-4000-8000-000000000011'::uuid,
    '10000000-0000-4000-8000-000000000001'::uuid,
    'warung-ayam-geprek-pesisir',
    'Warung Ayam Geprek Pesisir',
    'makanan_berat',
    'Ayam geprek renyah dengan sambal bawang segar setiap hari. Tersedia di Foodcourt Pesisir Plaza.',
    'Jl. Pesisir No. 12, Kec. Cipatujah',
    'Cipatujah',
    'https://maps.app.goo.gl/geprekpesisir',
    'https://placehold.co/200x200/0f766e/ffffff?text=AG',
    'https://placehold.co/1200x400/115e59/ffffff?text=Warung+Ayam+Geprek+Pesisir',
    'public',
    'approved',
    '00000000-0000-4000-8000-000000000001'::uuid,
    now(),
    false,
    90,
    '{"take_away": true, "dine_in": true, "pre_order": true, "bayar_kasir": true}'::jsonb
  ),
  (
    '20000000-0000-4000-8000-000000000002'::uuid,
    '00000000-0000-4000-8000-000000000012'::uuid,
    NULL,
    'kopi-senja',
    'Kopi Senja',
    'kopi_minuman',
    'Kopi susu gula aren dan racikan minuman segar untuk menemani sore hari Anda.',
    'Jl. Raya Singaparna No. 45, Kec. Singaparna',
    'Singaparna',
    'https://maps.app.goo.gl/kopisenja',
    'https://placehold.co/200x200/1e293b/ffffff?text=KS',
    'https://placehold.co/1200x400/334155/ffffff?text=Kopi+Senja',
    'public',
    'approved',
    '00000000-0000-4000-8000-000000000001'::uuid,
    now(),
    true,
    90,
    '{"take_away": true, "dine_in": true, "pre_order": false, "bayar_kasir": true}'::jsonb
  ),
  (
    '20000000-0000-4000-8000-000000000003'::uuid,
    '00000000-0000-4000-8000-000000000013'::uuid,
    NULL,
    'kue-bu-rahmi',
    'Kue Bu Rahmi',
    'jajanan_kue',
    'Aneka kue basah tradisional, risoles, dan lemper buatan rumah setiap pagi.',
    'Jl. Pasar Baru No. 8, Kec. Tasikmalaya',
    'Tasikmalaya',
    'https://maps.app.goo.gl/kueburahmi',
    'https://placehold.co/200x200/b45309/ffffff?text=KR',
    NULL,
    'private',
    'approved',
    NULL,
    NULL,
    false,
    90,
    '{"take_away": true, "dine_in": false, "pre_order": true, "bayar_kasir": true}'::jsonb
  )
ON CONFLICT (id) DO NOTHING;

-- PIN Mode Kasir default: 1234
INSERT INTO public.store_secrets (store_id, pin_hash)
VALUES
  ('20000000-0000-4000-8000-000000000001'::uuid, crypt('1234', gen_salt('bf'))),
  ('20000000-0000-4000-8000-000000000002'::uuid, crypt('1234', gen_salt('bf'))),
  ('20000000-0000-4000-8000-000000000003'::uuid, crypt('1234', gen_salt('bf')))
ON CONFLICT (store_id) DO NOTHING;

-- Meja milik Kopi Senja (standalone)
INSERT INTO public.store_tables (id, store_id, venue_id, nomor, kapasitas, aktif)
SELECT
  ('21000000-0000-4000-8000-00000000000' || n::text)::uuid,
  '20000000-0000-4000-8000-000000000002'::uuid,
  NULL,
  n,
  2,
  true
FROM generate_series(1, 5) AS n
ON CONFLICT DO NOTHING;

-- ----------------------------------------------------------------------------
-- 5. Produk & HPP (product_costs)
-- ----------------------------------------------------------------------------
INSERT INTO public.products (id, store_id, nama, kategori, harga, stok, ambang_stok, foto_url, aktif)
VALUES
  ('30000000-0000-4000-8000-000000000001'::uuid, '20000000-0000-4000-8000-000000000001'::uuid, 'Ayam Geprek Original', 'Ayam', 15000, 42, 5, 'https://placehold.co/400x400/0f766e/ffffff?text=Geprek+Ori', true),
  ('30000000-0000-4000-8000-000000000002'::uuid, '20000000-0000-4000-8000-000000000001'::uuid, 'Ayam Geprek Keju', 'Ayam', 20000, 30, 5, 'https://placehold.co/400x400/0f766e/ffffff?text=Geprek+Keju', true),
  ('30000000-0000-4000-8000-000000000003'::uuid, '20000000-0000-4000-8000-000000000001'::uuid, 'Es Teh Manis', 'Minuman', 5000, 88, 10, 'https://placehold.co/400x400/0f766e/ffffff?text=Es+Teh', true),
  ('30000000-0000-4000-8000-000000000004'::uuid, '20000000-0000-4000-8000-000000000001'::uuid, 'Tempe Goreng', 'Pelengkap', 6000, 3, 5, 'https://placehold.co/400x400/0f766e/ffffff?text=Tempe', true),
  ('30000000-0000-4000-8000-000000000005'::uuid, '20000000-0000-4000-8000-000000000002'::uuid, 'Kopi Susu Senja', 'Kopi', 18000, 50, 5, 'https://placehold.co/400x400/1e293b/ffffff?text=Kopi+Susu', true),
  ('30000000-0000-4000-8000-000000000006'::uuid, '20000000-0000-4000-8000-000000000002'::uuid, 'Matcha Latte', 'Non-Kopi', 22000, 25, 5, 'https://placehold.co/400x400/1e293b/ffffff?text=Matcha', true),
  ('30000000-0000-4000-8000-000000000007'::uuid, '20000000-0000-4000-8000-000000000003'::uuid, 'Risoles Mayo', 'Gorengan', 4000, 60, 10, 'https://placehold.co/400x400/b45309/ffffff?text=Risoles', true),
  ('30000000-0000-4000-8000-000000000008'::uuid, '20000000-0000-4000-8000-000000000003'::uuid, 'Lemper Ayam', 'Kue Basah', 3500, 40, 10, 'https://placehold.co/400x400/b45309/ffffff?text=Lemper', true)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.product_costs (product_id, store_id, hpp)
VALUES
  ('30000000-0000-4000-8000-000000000001'::uuid, '20000000-0000-4000-8000-000000000001'::uuid, 9000),
  ('30000000-0000-4000-8000-000000000002'::uuid, '20000000-0000-4000-8000-000000000001'::uuid, 12500),
  ('30000000-0000-4000-8000-000000000003'::uuid, '20000000-0000-4000-8000-000000000001'::uuid, 1500),
  ('30000000-0000-4000-8000-000000000004'::uuid, '20000000-0000-4000-8000-000000000001'::uuid, 2500),
  ('30000000-0000-4000-8000-000000000005'::uuid, '20000000-0000-4000-8000-000000000002'::uuid, 7500),
  ('30000000-0000-4000-8000-000000000006'::uuid, '20000000-0000-4000-8000-000000000002'::uuid, 10000),
  ('30000000-0000-4000-8000-000000000007'::uuid, '20000000-0000-4000-8000-000000000003'::uuid, 2000),
  ('30000000-0000-4000-8000-000000000008'::uuid, '20000000-0000-4000-8000-000000000003'::uuid, 1700)
ON CONFLICT (product_id) DO NOTHING;

-- ----------------------------------------------------------------------------
-- 6. Contoh Booking Meja, Transaksi Selesai (Online & POS), Ulasan, & Biaya
-- ----------------------------------------------------------------------------
INSERT INTO public.table_bookings (id, table_id, customer_id, waktu_mulai, waktu_selesai, status)
VALUES
  (
    '40000000-0000-4000-8000-000000000001'::uuid,
    '11000000-0000-4000-8000-000000000004'::uuid, -- Meja 4 Foodcourt Pesisir Plaza
    '00000000-0000-4000-8000-000000000021'::uuid,
    now() - interval '3 hours',
    now() - interval '90 minutes',
    'completed'
  )
ON CONFLICT (id) DO NOTHING;

-- Order 1: Online selesai + lunas (Ayam Geprek Pesisir)
INSERT INTO public.orders (
  id, kode, store_id, customer_id, booking_id, sumber, mode_layanan,
  nama_pelanggan, no_wa_pelanggan, catatan, status_pesanan, status_bayar, total, created_at
)
VALUES
  (
    '50000000-0000-4000-8000-000000000001'::uuid,
    'LK-0001',
    '20000000-0000-4000-8000-000000000001'::uuid,
    '00000000-0000-4000-8000-000000000021'::uuid,
    '40000000-0000-4000-8000-000000000001'::uuid,
    'online',
    'dine_in',
    'Rina Anggraini',
    '6281300000001',
    'Sambal dipisah',
    'completed',
    'paid',
    40000,
    now() - interval '2 hours'
  ),
  -- Order 2: Transaksi POS selesai + lunas (Ayam Geprek Pesisir)
  (
    '50000000-0000-4000-8000-000000000002'::uuid,
    'LK-0002',
    '20000000-0000-4000-8000-000000000001'::uuid,
    NULL,
    NULL,
    'pos',
    'take_away',
    'Pelanggan Kasir',
    NULL,
    NULL,
    'completed',
    'paid',
    45000,
    now() - interval '1 hour'
  ),
  -- Order 3: Online selesai + lunas (Kopi Senja)
  (
    '50000000-0000-4000-8000-000000000003'::uuid,
    'LK-0003',
    '20000000-0000-4000-8000-000000000002'::uuid,
    '00000000-0000-4000-8000-000000000022'::uuid,
    NULL,
    'online',
    'take_away',
    'Budi Santoso',
    '6281300000002',
    'Es sedikit',
    'completed',
    'paid',
    18000,
    now() - interval '4 hours'
  )
ON CONFLICT (id) DO NOTHING;

-- Pastikan sequence kode order berada di atas kode dummy
SELECT setval('public.order_code_seq', GREATEST(3, (SELECT last_value FROM public.order_code_seq)), true);

INSERT INTO public.order_items (id, order_id, product_id, nama_snapshot, harga_snapshot, qty)
VALUES
  ('60000000-0000-4000-8000-000000000001'::uuid, '50000000-0000-4000-8000-000000000001'::uuid, '30000000-0000-4000-8000-000000000001'::uuid, 'Ayam Geprek Original', 15000, 2),
  ('60000000-0000-4000-8000-000000000002'::uuid, '50000000-0000-4000-8000-000000000001'::uuid, '30000000-0000-4000-8000-000000000003'::uuid, 'Es Teh Manis', 5000, 2),
  ('60000000-0000-4000-8000-000000000003'::uuid, '50000000-0000-4000-8000-000000000002'::uuid, '30000000-0000-4000-8000-000000000002'::uuid, 'Ayam Geprek Keju', 20000, 2),
  ('60000000-0000-4000-8000-000000000004'::uuid, '50000000-0000-4000-8000-000000000002'::uuid, '30000000-0000-4000-8000-000000000003'::uuid, 'Es Teh Manis', 5000, 1),
  ('60000000-0000-4000-8000-000000000005'::uuid, '50000000-0000-4000-8000-000000000003'::uuid, '30000000-0000-4000-8000-000000000005'::uuid, 'Kopi Susu Senja', 18000, 1)
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.order_item_costs (order_item_id, store_id, hpp_snapshot)
VALUES
  ('60000000-0000-4000-8000-000000000001'::uuid, '20000000-0000-4000-8000-000000000001'::uuid, 9000),
  ('60000000-0000-4000-8000-000000000002'::uuid, '20000000-0000-4000-8000-000000000001'::uuid, 1500),
  ('60000000-0000-4000-8000-000000000003'::uuid, '20000000-0000-4000-8000-000000000001'::uuid, 12500),
  ('60000000-0000-4000-8000-000000000004'::uuid, '20000000-0000-4000-8000-000000000001'::uuid, 1500),
  ('60000000-0000-4000-8000-000000000005'::uuid, '20000000-0000-4000-8000-000000000002'::uuid, 7500)
ON CONFLICT (order_item_id) DO NOTHING;

INSERT INTO public.payments (id, order_id, metode, nominal, uang_diterima, kembalian, status, paid_at)
VALUES
  ('70000000-0000-4000-8000-000000000001'::uuid, '50000000-0000-4000-8000-000000000001'::uuid, 'online', 40000, NULL, NULL, 'paid', now() - interval '2 hours'),
  ('70000000-0000-4000-8000-000000000002'::uuid, '50000000-0000-4000-8000-000000000002'::uuid, 'tunai', 45000, 50000, 5000, 'paid', now() - interval '1 hour'),
  ('70000000-0000-4000-8000-000000000003'::uuid, '50000000-0000-4000-8000-000000000003'::uuid, 'online', 18000, NULL, NULL, 'paid', now() - interval '4 hours')
ON CONFLICT (id) DO NOTHING;

-- Ulasan untuk pesanan selesai (trigger otomatis menghitung rating_avg toko)
INSERT INTO public.reviews (id, order_id, store_id, customer_id, rating, komentar)
VALUES
  ('80000000-0000-4000-8000-000000000001'::uuid, '50000000-0000-4000-8000-000000000001'::uuid, '20000000-0000-4000-8000-000000000001'::uuid, '00000000-0000-4000-8000-000000000021'::uuid, 5, 'Ayamnya renyah, sambalnya mantap, pelayanan cepat!'),
  ('80000000-0000-4000-8000-000000000002'::uuid, '50000000-0000-4000-8000-000000000003'::uuid, '20000000-0000-4000-8000-000000000002'::uuid, '00000000-0000-4000-8000-000000000022'::uuid, 5, 'Kopi susunya pas, tidak terlalu manis.')
ON CONFLICT (id) DO NOTHING;

-- Biaya operasional bulan ini
INSERT INTO public.expenses (id, store_id, nama, nominal, tanggal)
VALUES
  ('90000000-0000-4000-8000-000000000001'::uuid, '20000000-0000-4000-8000-000000000001'::uuid, 'Sewa lapak foodcourt', 1500000, date_trunc('month', now())::date),
  ('90000000-0000-4000-8000-000000000002'::uuid, '20000000-0000-4000-8000-000000000001'::uuid, 'Listrik & gas', 450000, CURRENT_DATE)
ON CONFLICT (id) DO NOTHING;

-- Notifikasi contoh
INSERT INTO public.notifications (id, user_id, order_id, judul, isi, sudah_dibaca)
VALUES
  (
    'a0000000-0000-4000-8000-000000000001'::uuid,
    '00000000-0000-4000-8000-000000000021'::uuid,
    '50000000-0000-4000-8000-000000000001'::uuid,
    'Pesanan #LK-0001 Selesai',
    'Terima kasih telah memesan di Warung Ayam Geprek Pesisir. Jangan lupa beri ulasan!',
    false
  )
ON CONFLICT (id) DO NOTHING;
