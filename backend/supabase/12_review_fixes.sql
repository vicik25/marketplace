-- ============================================================================
-- LapakKita - 12_review_fixes.sql                    [PERBAIKAN DARI REVIEW]
-- Dua perbaikan kecil atas temuan saat membaca backend. BUKAN bagian dari
-- rancangan revisi; dipisah agar mudah dilepas bila tim tidak setuju.
-- (Perbaikan ketiga, "Selesai harus lunas", ada di 09 dan ditandai di sana.)
--
-- Bergantung pada  : 01-06
-- ============================================================================

SET search_path TO public, extensions;

-- ----------------------------------------------------------------------------
-- Perbaikan 1: nama pemberi ulasan tidak tampil di halaman toko.
--   Sebab : api.js membaca profiles lewat reviews, tetapi RLS profiles hanya
--           mengizinkan membaca profil sendiri, jadi nama selalu kosong.
--   Solusi: view yang hanya membuka kolom aman (tanpa nomor WA) untuk ulasan
--           yang tidak disembunyikan.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE VIEW public.store_reviews_public AS
SELECT
  r.id,
  r.order_id,
  r.store_id,
  r.rating,
  r.komentar,
  r.created_at,
  p.nama AS nama_pelanggan
FROM public.reviews r
JOIN public.profiles p ON p.id = r.customer_id
WHERE r.disembunyikan = false;

GRANT SELECT ON public.store_reviews_public TO anon, authenticated;

-- ----------------------------------------------------------------------------
-- Perbaikan 2: logo tidak bisa diunggah saat mendaftar toko.
--   Sebab : policy storage 05 memakai my_store_id(), padahal toko baru ada
--           setelah register_owner, dan register_owner mewajibkan logo_url.
--   Solusi: folder sementara owners/{user_id}/ yang boleh ditulis akun itu
--           sendiri. Alur: unggah logo ke sini, kirim URL-nya ke
--           register_owner, lalu file berikutnya ke stores/{store_id}/.
-- ----------------------------------------------------------------------------
DROP POLICY IF EXISTS "lapakkita_media_preregister_insert" ON storage.objects;
CREATE POLICY "lapakkita_media_preregister_insert"
  ON storage.objects FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'lapakkita-media'
    AND (storage.foldername(name))[1] = 'owners'
    AND (storage.foldername(name))[2] = auth.uid()::text
  );

DROP POLICY IF EXISTS "lapakkita_media_preregister_update" ON storage.objects;
CREATE POLICY "lapakkita_media_preregister_update"
  ON storage.objects FOR UPDATE
  TO authenticated
  USING (
    bucket_id = 'lapakkita-media'
    AND (storage.foldername(name))[1] = 'owners'
    AND (storage.foldername(name))[2] = auth.uid()::text
  )
  WITH CHECK (
    bucket_id = 'lapakkita-media'
    AND (storage.foldername(name))[1] = 'owners'
    AND (storage.foldername(name))[2] = auth.uid()::text
  );
