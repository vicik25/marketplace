\set ON_ERROR_STOP off
\pset pager off
\set rina '00000000-0000-4000-8000-000000000021'
\set budi '00000000-0000-4000-8000-000000000011'
\set sinta '00000000-0000-4000-8000-000000000012'
\set admin '00000000-0000-4000-8000-000000000001'
\set cust2 '00000000-0000-4000-8000-000000000022'
\set geprek '20000000-0000-4000-8000-000000000001'
\set kopi '20000000-0000-4000-8000-000000000002'
\set kue '20000000-0000-4000-8000-000000000003'
\set p1 '30000000-0000-4000-8000-000000000001'

-- buka sepanjang hari agar tes tidak tergantung jam
UPDATE stores SET jam_buka = (SELECT jsonb_object_agg(d::text, '{"open":"00:00","close":"23:59","closed":false}'::jsonb) FROM generate_series(0,6) d);

\echo '=== T1 tunai di toko yang QRIS mati (kopi: transfer mati) -> harus error'
SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', :'rina', false);
SELECT create_order(:'kopi'::uuid, '[]'::jsonb, 'take_away', 'transfer', now()+interval '30 min');
\echo '=== T2 toko private (kue) -> harus error'
SELECT create_order(:'kue'::uuid, '[{"product_id":"30000000-0000-4000-8000-000000000001","qty":1}]', 'take_away', 'tunai', now()+interval '30 min');
\echo '=== T3 metode ngawur -> error'
SELECT create_order(:'geprek'::uuid, '[{"product_id":"30000000-0000-4000-8000-000000000001","qty":1}]', 'take_away', 'dana', now()+interval '30 min');
\echo '=== T4 QRIS ok (order A), lalu TUNAI (order B), lalu legacy cash (order C)'
SELECT create_order(:'geprek'::uuid, '[{"product_id":"30000000-0000-4000-8000-000000000001","qty":2}]', 'take_away', 'qris', now()+interval '30 min') AS a \gset
SELECT create_order(:'geprek'::uuid, '[{"product_id":"30000000-0000-4000-8000-000000000003","qty":1}]', 'take_away', 'tunai', now()+interval '30 min') AS b \gset
SELECT create_order(:'geprek'::uuid, '[{"product_id":"30000000-0000-4000-8000-000000000003","qty":1}]', 'take_away', 'cash', now()+interval '30 min') AS c \gset
SELECT :'a'::jsonb ->> 'kode' kode_a, :'a'::jsonb ->> 'nomor_antrean' antrean_a, :'a'::jsonb ->> 'metode_bayar' m_a,
       :'b'::jsonb ->> 'nomor_antrean' antrean_b, :'c'::jsonb ->> 'nomor_antrean' antrean_c, :'c'::jsonb ->> 'metode_bayar' m_c;
SELECT (:'a'::jsonb ->> 'order_id') AS oa \gset
SELECT (:'b'::jsonb ->> 'order_id') AS ob \gset
SELECT (:'c'::jsonb ->> 'order_id') AS oc \gset

\echo '=== T5 Rina BISA baca info QRIS geprek (punya pesanan); kopi TIDAK (0 baris)'
SELECT store_id, nama_merchant, bank FROM store_payment_info ORDER BY 1;
\echo '=== T6 anon tidak bisa baca store_payment_info (0 baris / ditolak)'
RESET ROLE; SET ROLE anon; SELECT set_config('request.jwt.claim.sub', '', false);
SELECT count(*) AS anon_rows FROM store_payment_info;
\echo '=== T7 bukti untuk tunai -> error; bukti QRIS dengan path salah -> error'
SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', :'rina', false);
SELECT submit_payment_proof(:'ob'::uuid, :'ob' || '/x.jpg');
SELECT submit_payment_proof(:'oa'::uuid, 'orang-lain/x.jpg');
\echo '=== T8 pemilik konfirmasi sebelum ada bukti -> error'
SELECT set_config('request.jwt.claim.sub', :'budi', false);
SELECT confirm_payment(:'oa'::uuid);
\echo '=== T9 pemilik terima (confirmed) lalu mulai proses sebelum lunas -> error (QRIS)'
SELECT update_order_status(:'oa'::uuid, 'confirmed') ->> 'status_pesanan';
SELECT update_order_status(:'oa'::uuid, 'preparing');
\echo '=== T10 upload bukti (storage policy) lalu submit'
SELECT set_config('request.jwt.claim.sub', :'cust2', false);
INSERT INTO storage.objects (bucket_id, name) VALUES ('lapakkita-payment-proofs', :'oa' || '/curang.jpg');
SELECT set_config('request.jwt.claim.sub', :'rina', false);
INSERT INTO storage.objects (bucket_id, name) VALUES ('lapakkita-payment-proofs', :'oa' || '/bukti1.jpg');
SELECT submit_payment_proof(:'oa'::uuid, :'oa' || '/bukti1.jpg') ->> 'status_bayar';
\echo '=== T11 kirim bukti dua kali -> error'
SELECT submit_payment_proof(:'oa'::uuid, :'oa' || '/bukti2.jpg');
\echo '=== T12 siapa bisa baca bukti: Rina ya, Budi (pemilik) ya, Sinta tidak, admin tidak, cust2 tidak'
SELECT 'rina' who, count(*) FROM storage.objects WHERE bucket_id='lapakkita-payment-proofs';
SELECT set_config('request.jwt.claim.sub', :'budi', false);
SELECT 'budi' who, count(*) FROM storage.objects WHERE bucket_id='lapakkita-payment-proofs';
SELECT set_config('request.jwt.claim.sub', :'sinta', false);
SELECT 'sinta' who, count(*) FROM storage.objects WHERE bucket_id='lapakkita-payment-proofs';
SELECT set_config('request.jwt.claim.sub', :'admin', false);
SELECT 'admin' who, count(*) FROM storage.objects WHERE bucket_id='lapakkita-payment-proofs';
SELECT set_config('request.jwt.claim.sub', :'cust2', false);
SELECT 'cust2' who, count(*) FROM storage.objects WHERE bucket_id='lapakkita-payment-proofs';
\echo '=== T13 pemilik lain (Sinta) dan pelanggan tidak bisa konfirmasi'
SELECT set_config('request.jwt.claim.sub', :'sinta', false);
SELECT confirm_payment(:'oa'::uuid);
SELECT set_config('request.jwt.claim.sub', :'rina', false);
SELECT confirm_payment(:'oa'::uuid);
\echo '=== T14 pemilik tolak bukti tanpa alasan -> error; dengan alasan -> unpaid'
SELECT set_config('request.jwt.claim.sub', :'budi', false);
SELECT reject_payment_proof(:'oa'::uuid, '  ');
SELECT reject_payment_proof(:'oa'::uuid, 'Nominal tidak sesuai') ->> 'status_bayar';
\echo '=== T15 pelanggan upload ulang, pemilik konfirmasi, lalu proses sampai selesai'
SELECT set_config('request.jwt.claim.sub', :'rina', false);
INSERT INTO storage.objects (bucket_id, name) VALUES ('lapakkita-payment-proofs', :'oa' || '/bukti2.jpg');
SELECT submit_payment_proof(:'oa'::uuid, :'oa' || '/bukti2.jpg') ->> 'status_bayar';
SELECT set_config('request.jwt.claim.sub', :'budi', false);
SELECT confirm_payment(:'oa'::uuid) ->> 'status_bayar';
SELECT update_order_status(:'oa'::uuid, 'preparing') ->> 'status_pesanan';
SELECT update_order_status(:'oa'::uuid, 'ready') ->> 'status_pesanan';
SELECT update_order_status(:'oa'::uuid, 'completed') ->> 'status_pesanan';
\echo '=== T16 tunai: boleh diproses saat unpaid, tapi SELESAI ditolak sebelum lunas'
SELECT update_order_status(:'ob'::uuid, 'confirmed') ->> 'status_pesanan';
SELECT update_order_status(:'ob'::uuid, 'preparing') ->> 'status_pesanan';
SELECT update_order_status(:'ob'::uuid, 'ready') ->> 'status_pesanan';
SELECT update_order_status(:'ob'::uuid, 'completed');
SELECT confirm_payment(:'ob'::uuid) ->> 'status_bayar';
SELECT update_order_status(:'ob'::uuid, 'completed') ->> 'status_pesanan';
\echo '=== T17 order C: ditolak lalu coba konfirmasi bayar -> error, stok kembali'
SELECT update_order_status(:'oc'::uuid, 'rejected', 'Bahan habis') ->> 'status_pesanan';
SELECT confirm_payment(:'oc'::uuid);
\echo '=== T18 simpan seluruh notifikasi'
RESET ROLE;
SELECT p.nama AS penerima, n.judul, left(n.isi, 70) isi FROM notifications n JOIN profiles p ON p.id=n.user_id
 WHERE n.created_at > now() - interval '1 hour' AND n.judul NOT IN ('x') ORDER BY n.created_at, n.id;
