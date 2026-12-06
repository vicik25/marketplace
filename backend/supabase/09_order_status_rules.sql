-- ============================================================================
-- LapakKita - 09_order_status_rules.sql                      [REVISI RANCANGAN]
-- Aturan perubahan status pesanan yang bergantung pada pembayaran.
--
-- Bagian rancangan : 4.11 (lencana bayar), 5.3 ("Ubah status")
-- Bergantung pada  : 07, 08
--
-- update_order_status (dari 03) HANYA ditambah dua aturan. Semua aturan lama
-- (maju satu langkah, hanya pemilik, alasan tolak wajib, stok dan meja
-- dikembalikan saat ditolak/dibatalkan) tidak berubah. Tiap tambahan ditandai
-- [REVISI-09] di dalam fungsi:
--   (a) QRIS/transfer: "Mulai proses" ditolak sebelum status bayar = paid.
--   (b) "Selesai" ditolak bila belum lunas (agar laporan tidak bolong).
--   (c) Pemilik boleh membatalkan pesanan yang sudah diterima tetapi belum
--       dibayar (rancangan 5.5: "pemilik bisa membatalkan secara manual").
-- ============================================================================

SET search_path TO public, extensions;

CREATE OR REPLACE FUNCTION public.update_order_status(
  p_order_id uuid,
  p_next_status text,
  p_alasan_tolak text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_order public.orders%ROWTYPE;
  v_is_owner boolean := false;
  v_is_customer boolean := false;
  v_valid boolean := false;
  v_item record;
  v_metode text;  -- [REVISI-09]
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Autentikasi diperlukan';
  END IF;

  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pesanan tidak ditemukan';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.stores WHERE id = v_order.store_id AND owner_id = v_uid
  ) INTO v_is_owner;
  v_is_customer := (v_order.customer_id IS NOT NULL AND v_order.customer_id = v_uid);

  IF NOT v_is_owner AND NOT (v_is_customer AND p_next_status = 'cancelled' AND v_order.status_pesanan = 'placed') THEN
    RAISE EXCEPTION 'Anda tidak berwenang mengubah status pesanan ini';
  END IF;

  IF v_order.status_pesanan = 'placed' AND p_next_status IN ('confirmed', 'rejected', 'cancelled') THEN
    v_valid := true;
  ELSIF v_order.status_pesanan = 'confirmed' AND p_next_status = 'preparing' THEN
    v_valid := true;
  ELSIF v_order.status_pesanan = 'preparing' AND p_next_status = 'ready' THEN
    v_valid := true;
  ELSIF v_order.status_pesanan = 'ready' AND p_next_status = 'completed' THEN
    v_valid := true;
  ELSIF v_order.status_pesanan = 'confirmed' AND p_next_status = 'cancelled'
        AND v_is_owner AND v_order.status_bayar IN ('unpaid', 'waiting_confirmation') THEN
    -- [REVISI-09 c / rancangan 5.5] Pesanan sudah diterima tetapi tidak dibayar:
    -- pemilik boleh membatalkan manual agar stok dan meja kembali. Pesanan yang
    -- sudah lunas tidak bisa dibatalkan lewat jalur ini.
    v_valid := true;
  END IF;

  IF NOT v_valid THEN
    RAISE EXCEPTION 'Transisi status dari % ke % tidak diizinkan', v_order.status_pesanan, p_next_status;
  END IF;

  IF p_next_status = 'rejected' AND NULLIF(trim(COALESCE(p_alasan_tolak, '')), '') IS NULL THEN
    RAISE EXCEPTION 'Alasan penolakan wajib diisi';
  END IF;

  -- [REVISI-09 / aturan rancangan 5.3] Pesanan QRIS atau transfer baru boleh
  -- "Mulai proses" setelah pembayaran dikonfirmasi. Tunai boleh langsung.
  IF p_next_status = 'preparing' THEN
    SELECT metode INTO v_metode FROM public.payments
    WHERE order_id = p_order_id ORDER BY created_at DESC LIMIT 1;

    IF v_metode IN ('qris', 'transfer') AND v_order.status_bayar <> 'paid' THEN
      RAISE EXCEPTION 'Pembayaran % belum dikonfirmasi, pesanan belum bisa diproses', upper(v_metode);
    END IF;
  END IF;

  -- [REVISI-09 / perbaikan temuan review] Pesanan "selesai" tetapi belum lunas
  -- tidak akan muncul di laporan (get_report hanya menghitung completed + paid).
  -- Karena itu pesanan harus lunas dulu sebelum Selesai. Hapus blok ini bila
  -- tim memilih aturan lain.
  IF p_next_status = 'completed' AND v_order.status_bayar <> 'paid' THEN
    RAISE EXCEPTION 'Pesanan belum lunas. Konfirmasi pembayaran dulu sebelum menyelesaikan';
  END IF;

  UPDATE public.orders
  SET
    status_pesanan = p_next_status,
    alasan_tolak = CASE
      WHEN p_next_status IN ('rejected', 'cancelled') THEN NULLIF(trim(COALESCE(p_alasan_tolak, '')), '')
      ELSE alasan_tolak
    END
  WHERE id = p_order_id
  RETURNING * INTO v_order;

  -- Jika ditolak / dibatalkan, kembalikan stok & lepas meja (jika tidak dipakai pesanan aktif lain)
  IF p_next_status IN ('rejected', 'cancelled') THEN
    FOR v_item IN
      SELECT product_id, qty FROM public.order_items WHERE order_id = p_order_id
    LOOP
      UPDATE public.products
      SET stok = stok + v_item.qty
      WHERE id = v_item.product_id;
    END LOOP;

    IF v_order.booking_id IS NOT NULL THEN
      IF NOT EXISTS (
        SELECT 1 FROM public.orders
        WHERE booking_id = v_order.booking_id
          AND id <> p_order_id
          AND status_pesanan NOT IN ('rejected', 'cancelled', 'completed')
      ) THEN
        UPDATE public.table_bookings
        SET status = 'cancelled'
        WHERE id = v_order.booking_id AND status = 'active';
      END IF;
    END IF;
  END IF;

  RETURN to_jsonb(v_order);
END;
$$;
