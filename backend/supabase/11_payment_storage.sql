-- ============================================================================
-- LapakKita - 11_payment_storage.sql                         [REVISI RANCANGAN]
-- Bucket PRIVAT untuk bukti bayar + kebijakan aksesnya.
--
-- Bagian rancangan : 5.2 (Storage), 5.4 (payments dan bukti bayar)
-- Bergantung pada  : 07 (kolom payments.bukti_path), 08 (submit_payment_proof)
--
-- Aturan (sesuai rancangan: "hanya pelanggan pengunggah dan pemilik toko
-- terkait yang bisa membaca"):
--   Path file : {order_id}/{nama-file}        mis. 7c1f.../1733450000.jpg
--   Unggah    : pelanggan pemilik pesanan itu, selama bayar masih 'unpaid'
--   Baca      : pelanggan pemilik pesanan itu ATAU pemilik toko pesanan itu
--   Ubah/hapus: tidak diizinkan (bukti dianggap catatan; unggah ulang = file baru)
--   Admin     : tidak punya akses (rancangan 5.4)
--
-- Gambar QRIS toko TIDAK di sini: ia memakai bucket publik lapakkita-media
-- (folder stores/{store_id}/), tautannya hanya terbaca lewat store_payment_info.
-- ============================================================================

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'lapakkita-payment-proofs',
  'lapakkita-payment-proofs',
  false,                                          -- PRIVAT
  2097152,                                        -- maksimal 2 MB
  ARRAY['image/jpeg', 'image/png', 'image/webp']
)
ON CONFLICT (id) DO UPDATE
SET
  public = EXCLUDED.public,
  file_size_limit = EXCLUDED.file_size_limit,
  allowed_mime_types = EXCLUDED.allowed_mime_types;

-- Unggah: hanya ke folder pesanan miliknya yang masih menunggu pembayaran
DROP POLICY IF EXISTS "payment_proofs_customer_insert" ON storage.objects;
CREATE POLICY "payment_proofs_customer_insert"
  ON storage.objects FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'lapakkita-payment-proofs'
    AND EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.id::text = (storage.foldername(name))[1]
        AND o.customer_id = auth.uid()
        AND o.status_bayar = 'unpaid'
        AND o.status_pesanan NOT IN ('rejected', 'cancelled', 'completed')
    )
  );

-- Baca: pelanggan pemilik pesanan, atau pemilik toko pesanan tersebut
DROP POLICY IF EXISTS "payment_proofs_customer_or_owner_select" ON storage.objects;
CREATE POLICY "payment_proofs_customer_or_owner_select"
  ON storage.objects FOR SELECT
  TO authenticated
  USING (
    bucket_id = 'lapakkita-payment-proofs'
    AND EXISTS (
      SELECT 1 FROM public.orders o
      JOIN public.stores s ON s.id = o.store_id
      WHERE o.id::text = (storage.foldername(name))[1]
        AND (o.customer_id = auth.uid() OR s.owner_id = auth.uid())
    )
  );
