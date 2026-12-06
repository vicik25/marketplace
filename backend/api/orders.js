/**
 * orders.js - pesanan sisi pelanggan
 * Penanggung jawab : Anggota A
 * Checkout, riwayat pesanan, dan ulasan.
 */
import { supabase } from '../supabaseClient.js';
import { getSession } from './auth.js';

/** Metode bayar yang dikenali sistem (harus sama dengan 07_payment_schema.sql). */
export const PAYMENT_METHODS = ['tunai', 'qris', 'transfer'];

/**
 * Checkout online (RPC create_order).
 * @param {'tunai'|'qris'|'transfer'} paymentChannel  harus salah satu metode yang diaktifkan toko
 *   (stores.metode_bayar_aktif). Hasil: { order_id, kode, total, nomor_antrean, metode_bayar, ... }
 *   Untuk qris/transfer, lanjutkan dengan getStorePaymentInfo() lalu uploadPaymentProof().
 */
export async function createOrder({
  storeId,
  items,
  modeLayanan,
  paymentChannel,
  waktuAmbil = null,
  tableId = null,
  bookingId = null,
  catatan = null,
}) {
  if (!PAYMENT_METHODS.includes(paymentChannel)) {
    throw new Error('Pilih metode pembayaran: tunai, QRIS, atau transfer.');
  }

  const { data, error } = await supabase.rpc('create_order', {
    p_store_id: storeId,
    p_items: items,
    p_mode_layanan: modeLayanan,
    p_payment_channel: paymentChannel,
    p_waktu_ambil: waktuAmbil,
    p_table_id: tableId,
    p_booking_id: bookingId,
    p_catatan: catatan,
  });

  if (error) throw error;
  return data;
}

export async function fetchMyOrders() {
  const session = await getSession();
  if (!session?.user) return [];

  const { data, error } = await supabase
    .from('orders')
    .select(`
      *,
      stores(id, nama, slug, logo_url),
      order_items(id, product_id, nama_snapshot, harga_snapshot, qty, subtotal),
      payments(id, metode, nominal, status, paid_at, bukti_path, bukti_diunggah_at, alasan_bukti_ditolak, dikonfirmasi_at),
      reviews(id, rating, komentar),
      table_bookings(id, table_id, waktu_mulai, waktu_selesai, store_tables(nomor))
    `)
    .eq('customer_id', session.user.id)
    .order('created_at', { ascending: false });

  if (error) throw error;
  return data || [];
}

export async function submitReview({ orderId, storeId, rating, komentar = null }) {
  const session = await getSession();
  if (!session?.user) throw new Error('Silakan masuk terlebih dahulu.');

  const { data, error } = await supabase
    .from('reviews')
    .insert({
      order_id: orderId,
      store_id: storeId,
      customer_id: session.user.id,
      rating,
      komentar: komentar?.trim() || null,
    })
    .select()
    .single();

  if (error) throw error;
  return data;
}
