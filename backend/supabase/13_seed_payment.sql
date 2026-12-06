-- ============================================================================
-- LapakKita - 13_seed_payment.sql                                  [DATA DUMMY]
-- Melengkapi data dummy 06 agar fitur pembayaran manual bisa dicoba.
--
-- Bergantung pada  : 06, 07
-- Hasil            : Warung Ayam Geprek -> tunai + QRIS + transfer
--                    Kopi Senja         -> tunai + QRIS
--                    Kue Bu Rahmi       -> tunai saja (toko Private)
-- Aman dijalankan ulang.
-- ============================================================================

SET search_path TO public, extensions;

INSERT INTO public.store_payment_info (store_id, qris_url, nama_merchant, bank, no_rekening, atas_nama)
VALUES
  (
    '20000000-0000-4000-8000-000000000001'::uuid,
    'https://placehold.co/600x600/ffffff/000000?text=QRIS+Warung+Geprek',
    'WARUNG AYAM GEPREK PESISIR',
    'BCA', '1234567890', 'Budi Santoso'
  ),
  (
    '20000000-0000-4000-8000-000000000002'::uuid,
    'https://placehold.co/600x600/ffffff/000000?text=QRIS+Kopi+Senja',
    'KOPI SENJA',
    NULL, NULL, NULL
  )
ON CONFLICT (store_id) DO UPDATE
SET
  qris_url = EXCLUDED.qris_url,
  nama_merchant = EXCLUDED.nama_merchant,
  bank = EXCLUDED.bank,
  no_rekening = EXCLUDED.no_rekening,
  atas_nama = EXCLUDED.atas_nama;

UPDATE public.stores
SET metode_bayar_aktif = '{"tunai": true, "qris": true, "transfer": true}'::jsonb
WHERE id = '20000000-0000-4000-8000-000000000001'::uuid;

UPDATE public.stores
SET metode_bayar_aktif = '{"tunai": true, "qris": true, "transfer": false}'::jsonb
WHERE id = '20000000-0000-4000-8000-000000000002'::uuid;
