\set ON_ERROR_STOP off
\pset pager off
\set rina '00000000-0000-4000-8000-000000000021'
\set budi '00000000-0000-4000-8000-000000000011'
\set sinta '00000000-0000-4000-8000-000000000012'
\set cust2 '00000000-0000-4000-8000-000000000022'
\set geprek '20000000-0000-4000-8000-000000000001'
\set kopi '20000000-0000-4000-8000-000000000002'
\echo '--- stok Ayam Geprek Original sebelum'
SELECT stok FROM products WHERE id='30000000-0000-4000-8000-000000000001';
SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', :'rina', false) \gset
SELECT create_order(:'geprek'::uuid, '[{"product_id":"30000000-0000-4000-8000-000000000001","qty":3}]', 'take_away', 'transfer', now()+interval '30 min') ->> 'order_id' AS o1 \gset
SELECT set_config('request.jwt.claim.sub', :'cust2', false) \gset
SELECT create_order(:'geprek'::uuid, '[{"product_id":"30000000-0000-4000-8000-000000000003","qty":1}]', 'take_away', 'tunai', now()+interval '30 min') ->> 'order_id' AS o2 \gset
RESET ROLE;
\echo '--- stok setelah pesan 3 (harus turun 3 dari sebelum)'
SELECT stok FROM products WHERE id='30000000-0000-4000-8000-000000000001';

\echo '=== U1 pesan cepat: Sinta (bukan pemilik geprek) -> error'
SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', :'sinta', false) \gset
SELECT send_quick_message(:'geprek'::uuid, 'halo');
\echo '=== U2 Budi: pesan kosong, >100 karakter -> error'
SELECT set_config('request.jwt.claim.sub', :'budi', false) \gset
SELECT send_quick_message(:'geprek'::uuid, '');
SELECT send_quick_message(:'geprek'::uuid, repeat('x',101));
\echo '=== U3 Budi: ke satu pesanan -> 1; ke semua aktif -> jumlah pesanan aktif'
SELECT send_quick_message(:'geprek'::uuid, 'Terlambat 15 menit ya', :'o1'::uuid) AS satu;
SELECT send_quick_message(:'geprek'::uuid, 'Toko tutup mendadak') AS semua;
\echo '=== U4 pesanan milik toko lain / tidak aktif -> error'
SELECT send_quick_message(:'kopi'::uuid, 'halo', :'o1'::uuid);
RESET ROLE;
SELECT p.nama, n.judul, n.isi FROM notifications n JOIN profiles p ON p.id=n.user_id WHERE n.judul LIKE 'Pesan dari%' ORDER BY n.created_at;

\echo '=== V1 pelanggan membatalkan -> pemilik diberi tahu, stok kembali'
SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', :'rina', false) \gset
SELECT update_order_status(:'o1'::uuid, 'cancelled', 'salah pesan') ->> 'status_pesanan';
RESET ROLE;
SELECT stok AS stok_setelah_batal FROM products WHERE id='30000000-0000-4000-8000-000000000001';
SELECT judul, isi FROM notifications WHERE judul='Pesanan dibatalkan' ORDER BY created_at DESC LIMIT 1;

\echo '=== W1 view ulasan publik: anon melihat nama, tanpa no WA'
SET ROLE anon; SELECT set_config('request.jwt.claim.sub', '', false) \gset
SELECT nama_pelanggan, rating FROM store_reviews_public;
SELECT column_name FROM information_schema.columns WHERE table_name='store_reviews_public' ORDER BY ordinal_position;
\echo '=== W2 ulasan yang disembunyikan tidak muncul'
RESET ROLE; UPDATE reviews SET disembunyikan=true;
SET ROLE anon; SELECT count(*) AS tampil FROM store_reviews_public;
RESET ROLE; UPDATE reviews SET disembunyikan=false;

\echo '=== X1 upload logo sebelum toko ada: ke folder sendiri OK, folder orang lain ditolak'
SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', :'cust2', false) \gset
INSERT INTO storage.objects (bucket_id, name) VALUES ('lapakkita-media', 'owners/' || :'cust2' || '/logo.png');
INSERT INTO storage.objects (bucket_id, name) VALUES ('lapakkita-media', 'owners/' || :'rina' || '/logo.png');
INSERT INTO storage.objects (bucket_id, name) VALUES ('lapakkita-media', 'stores/' || :'geprek' || '/logo.png');
RESET ROLE;

\echo '=== Y1 nomor antrean unik per toko per hari (tidak ada duplikat)'
SELECT store_id, tanggal_antrean, nomor_antrean, count(*) FROM orders WHERE nomor_antrean IS NOT NULL GROUP BY 1,2,3 HAVING count(*)>1;
SELECT kode, nomor_antrean FROM orders WHERE store_id=:'geprek' ORDER BY created_at;
\echo '=== Y2 bukti: upload ke pesanan batal -> ditolak'
SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', :'rina', false) \gset
INSERT INTO storage.objects (bucket_id, name) VALUES ('lapakkita-payment-proofs', :'o1' || '/telat.jpg');
SELECT submit_payment_proof(:'o1'::uuid, :'o1' || '/telat.jpg');
RESET ROLE;
\echo '=== Z1 fungsi internal tidak bisa dipanggil klien'
SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', :'rina', false) \gset
SELECT notify_user(:'rina'::uuid, NULL, 'palsu', 'palsu');
SELECT next_queue_number(:'geprek'::uuid, current_date);
RESET ROLE;
\echo '=== Z2 klien tidak bisa menulis notifications / payments langsung'
SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', :'rina', false) \gset
INSERT INTO notifications (user_id, judul, isi) VALUES (:'rina'::uuid, 'a','b');
UPDATE payments SET status='paid';
UPDATE orders SET status_bayar='paid';
RESET ROLE;
SELECT count(*) AS payments_paid_ilegal FROM payments WHERE status='paid' AND dikonfirmasi_oleh IS NULL AND metode<>'tunai';
