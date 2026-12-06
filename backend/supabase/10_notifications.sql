-- ============================================================================
-- LapakKita - 10_notifications.sql                           [REVISI RANCANGAN]
-- Pencatatan notifikasi di database + pesan cepat dari toko.
--
-- Bagian rancangan : 4.11 (butir 6 dan 9), 5.3 ("Notifikasi", "Pesan cepat")
-- Bergantung pada  : 07, 08, 09
--
-- Pembagian tugas:
--   DATABASE (file ini) : mencatat setiap kejadian ke tabel notifications.
--   EDGE FUNCTION (belum dibuat) : membaca baris baru di notifications lalu
--                                  mengirim push FCM ke push_tokens.
-- Dengan begitu dua jalur (push dan riwayat dalam aplikasi) tidak bisa saling
-- berbeda isi, dan Realtime pada notifications tetap jadi cadangan.
--
-- Daftar isi:
--   1. notify_user              [BARU]  internal - menulis satu notifikasi
--   2. notify_on_order_change   [BARU]  trigger  - SEMUA aturan kapan notifikasi
--                                       dikirim ada di satu fungsi ini
--   3. send_quick_message       [BARU]  pemilik  - pesan cepat ke pelanggan
-- ============================================================================

SET search_path TO public, extensions;

-- ----------------------------------------------------------------------------
-- 1. notify_user  [BARU]  (internal; tidak bisa dipanggil dari klien)
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.notify_user(
  p_user_id uuid,
  p_order_id uuid,
  p_judul text,
  p_isi text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
BEGIN
  IF p_user_id IS NULL THEN
    RETURN;
  END IF;

  INSERT INTO public.notifications (user_id, order_id, judul, isi)
  VALUES (p_user_id, p_order_id, p_judul, p_isi);
END;
$$;

REVOKE EXECUTE ON FUNCTION public.notify_user(uuid, uuid, text, text) FROM PUBLIC, anon, authenticated;

-- ----------------------------------------------------------------------------
-- 2. notify_on_order_change  [BARU]  (trigger pada orders)
--
--    Kejadian                              Penerima    Judul
--    ------------------------------------  ----------  ---------------------
--    Pesanan online dibuat                 pemilik     Pesanan baru
--    status_pesanan -> confirmed           pelanggan   Pesanan diterima
--    status_pesanan -> rejected            pelanggan   Pesanan ditolak (+alasan)
--    status_pesanan -> ready               pelanggan   Pesanan siap
--    status_pesanan -> cancelled (oleh     pemilik     Pesanan dibatalkan
--      pelanggan sendiri)
--    status_pesanan -> cancelled (lainnya) pelanggan   Pesanan dibatalkan
--    status_bayar -> waiting_confirmation  pemilik     Bukti bayar masuk
--    status_bayar -> paid                  pelanggan   Pembayaran dikonfirmasi
--    waiting_confirmation -> unpaid        pelanggan   Bukti bayar ditolak (+alasan)
--
--    Pesanan POS (customer_id kosong) tidak mengirim notifikasi ke pelanggan.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.notify_on_order_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_owner_id uuid;
  v_alasan text;
  v_antrean text := '';
BEGIN
  SELECT owner_id INTO v_owner_id FROM public.stores WHERE id = NEW.store_id;

  IF NEW.nomor_antrean IS NOT NULL THEN
    v_antrean := ' (antrean no. ' || NEW.nomor_antrean || ')';
  END IF;

  -- Pesanan baru -> pemilik
  IF TG_OP = 'INSERT' THEN
    IF NEW.sumber = 'online' THEN
      PERFORM public.notify_user(
        v_owner_id, NEW.id, 'Pesanan baru',
        'Pesanan ' || NEW.kode || v_antrean || ' dari ' || NEW.nama_pelanggan || ' masuk.'
      );
    END IF;
    RETURN NULL;
  END IF;

  -- Perubahan status pesanan
  IF NEW.status_pesanan IS DISTINCT FROM OLD.status_pesanan THEN
    IF NEW.status_pesanan = 'confirmed' THEN
      PERFORM public.notify_user(NEW.customer_id, NEW.id, 'Pesanan diterima',
        'Pesanan ' || NEW.kode || ' diterima toko.');
    ELSIF NEW.status_pesanan = 'rejected' THEN
      PERFORM public.notify_user(NEW.customer_id, NEW.id, 'Pesanan ditolak',
        'Pesanan ' || NEW.kode || ' ditolak. Alasan: ' || COALESCE(NEW.alasan_tolak, '-'));
    ELSIF NEW.status_pesanan = 'ready' THEN
      PERFORM public.notify_user(NEW.customer_id, NEW.id, 'Pesanan siap',
        'Pesanan ' || NEW.kode || ' siap diambil atau disajikan.');
    ELSIF NEW.status_pesanan = 'cancelled' THEN
      IF auth.uid() IS NOT NULL AND auth.uid() = NEW.customer_id THEN
        PERFORM public.notify_user(v_owner_id, NEW.id, 'Pesanan dibatalkan',
          'Pelanggan membatalkan pesanan ' || NEW.kode || '.');
      ELSE
        PERFORM public.notify_user(NEW.customer_id, NEW.id, 'Pesanan dibatalkan',
          'Pesanan ' || NEW.kode || ' dibatalkan.');
      END IF;
    END IF;
  END IF;

  -- Perubahan status bayar
  IF NEW.status_bayar IS DISTINCT FROM OLD.status_bayar THEN
    IF NEW.status_bayar = 'waiting_confirmation' THEN
      PERFORM public.notify_user(v_owner_id, NEW.id, 'Bukti bayar masuk',
        'Pelanggan mengunggah bukti bayar untuk pesanan ' || NEW.kode || '. Mohon dicek.');
    ELSIF NEW.status_bayar = 'paid' THEN
      PERFORM public.notify_user(NEW.customer_id, NEW.id, 'Pembayaran dikonfirmasi',
        'Pembayaran pesanan ' || NEW.kode || ' sudah dikonfirmasi toko.');
    ELSIF NEW.status_bayar = 'unpaid' AND OLD.status_bayar = 'waiting_confirmation' THEN
      SELECT alasan_bukti_ditolak INTO v_alasan FROM public.payments
      WHERE order_id = NEW.id ORDER BY updated_at DESC LIMIT 1;
      PERFORM public.notify_user(NEW.customer_id, NEW.id, 'Bukti bayar ditolak',
        'Bukti bayar pesanan ' || NEW.kode || ' ditolak. Alasan: ' || COALESCE(v_alasan, '-')
        || '. Silakan unggah ulang.');
    END IF;
  END IF;

  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_orders_notify ON public.orders;
CREATE TRIGGER trg_orders_notify
  AFTER INSERT OR UPDATE OF status_pesanan, status_bayar ON public.orders
  FOR EACH ROW EXECUTE FUNCTION public.notify_on_order_change();

-- ----------------------------------------------------------------------------
-- 3. send_quick_message  [BARU]  (pemilik / kasir)
--    p_order_id diisi  -> satu pesanan aktif
--    p_order_id kosong -> semua pesanan aktif toko (mis. toko tutup mendadak)
--    "Aktif" = placed, confirmed, preparing, ready, dan punya akun pelanggan.
--    Template (bahan habis, terlambat 15 menit, ...) dipilih di tampilan;
--    fungsi ini hanya menerima teks akhirnya, maksimal 100 karakter.
--    Mengembalikan jumlah notifikasi yang dibuat.
-- ----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.send_quick_message(
  p_store_id uuid,
  p_pesan text,
  p_order_id uuid DEFAULT NULL
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_store public.stores%ROWTYPE;
  v_pesan text := NULLIF(trim(COALESCE(p_pesan, '')), '');
  v_count integer := 0;
  v_order record;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Autentikasi diperlukan';
  END IF;

  SELECT * INTO v_store FROM public.stores WHERE id = p_store_id;
  IF NOT FOUND OR v_store.owner_id <> v_uid THEN
    RAISE EXCEPTION 'Anda tidak memiliki akses ke toko ini';
  END IF;

  IF v_pesan IS NULL THEN
    RAISE EXCEPTION 'Pesan tidak boleh kosong';
  END IF;
  IF char_length(v_pesan) > 100 THEN
    RAISE EXCEPTION 'Pesan maksimal 100 karakter';
  END IF;

  FOR v_order IN
    SELECT id, customer_id, kode
    FROM public.orders
    WHERE store_id = p_store_id
      AND customer_id IS NOT NULL
      AND status_pesanan IN ('placed', 'confirmed', 'preparing', 'ready')
      AND (p_order_id IS NULL OR id = p_order_id)
  LOOP
    PERFORM public.notify_user(
      v_order.customer_id, v_order.id,
      'Pesan dari ' || v_store.nama,
      v_order.kode || ': ' || v_pesan
    );
    v_count := v_count + 1;
  END LOOP;

  IF p_order_id IS NOT NULL AND v_count = 0 THEN
    RAISE EXCEPTION 'Pesanan tidak ditemukan, bukan milik toko ini, atau sudah tidak aktif';
  END IF;

  RETURN v_count;
END;
$$;
