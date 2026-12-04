-- ============================================================================
-- LapakKita - 05_storage.sql
-- Konfigurasi bucket Supabase Storage & kebijakan RLS storage.objects
-- ============================================================================

-- Bucket publik untuk foto menu, logo toko/foodcourt, dan banner toko/foodcourt
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
  'lapakkita-media',
  'lapakkita-media',
  true,
  2097152, -- Maksimal 2 MB per file
  ARRAY['image/jpeg', 'image/png', 'image/webp']
)
ON CONFLICT (id) DO UPDATE
SET
  public = EXCLUDED.public,
  file_size_limit = EXCLUDED.file_size_limit,
  allowed_mime_types = EXCLUDED.allowed_mime_types;

-- Baca publik semua aset di bucket lapakkita-media
DROP POLICY IF EXISTS "lapakkita_media_public_read" ON storage.objects;
CREATE POLICY "lapakkita_media_public_read"
  ON storage.objects FOR SELECT
  TO anon, authenticated
  USING (bucket_id = 'lapakkita-media');

-- Pemilik toko hanya boleh upload/ubah/hapus ke folder stores/{store_id}/ miliknya
DROP POLICY IF EXISTS "lapakkita_media_owner_insert" ON storage.objects;
CREATE POLICY "lapakkita_media_owner_insert"
  ON storage.objects FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'lapakkita-media'
    AND (storage.foldername(name))[1] = 'stores'
    AND (storage.foldername(name))[2] = public.my_store_id()::text
  );

DROP POLICY IF EXISTS "lapakkita_media_owner_update" ON storage.objects;
CREATE POLICY "lapakkita_media_owner_update"
  ON storage.objects FOR UPDATE
  TO authenticated
  USING (
    bucket_id = 'lapakkita-media'
    AND (storage.foldername(name))[1] = 'stores'
    AND (storage.foldername(name))[2] = public.my_store_id()::text
  )
  WITH CHECK (
    bucket_id = 'lapakkita-media'
    AND (storage.foldername(name))[1] = 'stores'
    AND (storage.foldername(name))[2] = public.my_store_id()::text
  );

DROP POLICY IF EXISTS "lapakkita_media_owner_delete" ON storage.objects;
CREATE POLICY "lapakkita_media_owner_delete"
  ON storage.objects FOR DELETE
  TO authenticated
  USING (
    bucket_id = 'lapakkita-media'
    AND (storage.foldername(name))[1] = 'stores'
    AND (storage.foldername(name))[2] = public.my_store_id()::text
  );

-- Admin boleh upload/ubah/hapus aset foodcourt di folder venues/{venue_id}/
DROP POLICY IF EXISTS "lapakkita_media_admin_venue_insert" ON storage.objects;
CREATE POLICY "lapakkita_media_admin_venue_insert"
  ON storage.objects FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'lapakkita-media'
    AND (storage.foldername(name))[1] = 'venues'
    AND public.is_admin()
  );

DROP POLICY IF EXISTS "lapakkita_media_admin_venue_update" ON storage.objects;
CREATE POLICY "lapakkita_media_admin_venue_update"
  ON storage.objects FOR UPDATE
  TO authenticated
  USING (
    bucket_id = 'lapakkita-media'
    AND (storage.foldername(name))[1] = 'venues'
    AND public.is_admin()
  )
  WITH CHECK (
    bucket_id = 'lapakkita-media'
    AND (storage.foldername(name))[1] = 'venues'
    AND public.is_admin()
  );

DROP POLICY IF EXISTS "lapakkita_media_admin_venue_delete" ON storage.objects;
CREATE POLICY "lapakkita_media_admin_venue_delete"
  ON storage.objects FOR DELETE
  TO authenticated
  USING (
    bucket_id = 'lapakkita-media'
    AND (storage.foldername(name))[1] = 'venues'
    AND public.is_admin()
  );
