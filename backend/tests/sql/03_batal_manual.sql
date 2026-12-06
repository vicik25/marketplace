\set ON_ERROR_STOP off
\set rina '00000000-0000-4000-8000-000000000021'
\set budi '00000000-0000-4000-8000-000000000011'
SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', :'rina', false) \gset
SELECT create_order('20000000-0000-4000-8000-000000000001'::uuid, '[{"product_id":"30000000-0000-4000-8000-000000000001","qty":2}]', 'take_away', 'qris', now()+interval '30 min') ->> 'order_id' AS o \gset
RESET ROLE; SELECT stok AS stok_setelah_pesan FROM products WHERE id='30000000-0000-4000-8000-000000000001';
SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', :'budi', false) \gset
\echo '--- Terima, lalu batalkan karena tidak dibayar: boleh'
SELECT update_order_status(:'o'::uuid,'confirmed') ->> 'status_pesanan';
SELECT update_order_status(:'o'::uuid,'cancelled','Tidak dibayar') ->> 'status_pesanan';
RESET ROLE; SELECT stok AS stok_setelah_batal FROM products WHERE id='30000000-0000-4000-8000-000000000001';
\echo '--- Pesanan yang SUDAH lunas dan diproses: tidak boleh dibatalkan lewat jalur ini'
SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', :'rina', false) \gset
SELECT create_order('20000000-0000-4000-8000-000000000001'::uuid, '[{"product_id":"30000000-0000-4000-8000-000000000003","qty":1}]', 'take_away', 'tunai', now()+interval '30 min') ->> 'order_id' AS o2 \gset
SELECT set_config('request.jwt.claim.sub', :'budi', false) \gset
SELECT update_order_status(:'o2'::uuid,'confirmed') ->> 'status_pesanan';
SELECT confirm_payment(:'o2'::uuid) ->> 'status_bayar';
SELECT update_order_status(:'o2'::uuid,'cancelled','iseng');
\echo '--- Pelanggan tetap tidak boleh membatalkan setelah diterima'
SELECT set_config('request.jwt.claim.sub', :'rina', false) \gset
SELECT create_order('20000000-0000-4000-8000-000000000001'::uuid, '[{"product_id":"30000000-0000-4000-8000-000000000003","qty":1}]', 'take_away', 'tunai', now()+interval '30 min') ->> 'order_id' AS o3 \gset
SELECT set_config('request.jwt.claim.sub', :'budi', false) \gset
SELECT update_order_status(:'o3'::uuid,'confirmed') ->> 'status_pesanan';
SELECT set_config('request.jwt.claim.sub', :'rina', false) \gset
SELECT update_order_status(:'o3'::uuid,'cancelled','berubah pikiran');
