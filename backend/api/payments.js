/**
 * payments.js - pembayaran manual (QRIS / transfer / tunai)
 * Penanggung jawab : Anggota A (bagian pelanggan), B (bagian pemilik)
 * Alur: pelanggan bayar ke toko -> unggah bukti -> pemilik/kasir konfirmasi atau tolak.
 * Rancangan: bagian 4.7, 4.8, 4.11, 4.12 dan 5.3. SQL terkait: 07, 08, 11.
 */
import { supabase, getSupabaseConfig } from '../supabaseClient.js';
import { ALLOWED_IMAGE_TYPES, MAX_IMAGE_BYTES } from './helpers.js';
import { PAYMENT_METHODS } from './orders.js';

const EXT_BY_TYPE = { 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp' };

function proofBucket() {
  return getSupabaseConfig().paymentProofBucket || 'lapakkita-payment-proofs';
}

// ---------------------------------------------------------------------------
// Pemilik: pengaturan metode bayar toko (Pengaturan toko, 4.12)
// ---------------------------------------------------------------------------

/**
 * Data QRIS dan rekening. Pemilik membaca miliknya; pelanggan hanya bisa membaca
 * setelah punya pesanan di toko itu (selain itu hasilnya null).
 */
export async function getStorePaymentInfo(storeId) {
  const { data, error } = await supabase
    .from('store_payment_info')
    .select('*')
    .eq('store_id', storeId)
    .maybeSingle();

  if (error) throw error;
  return data;
}

/**
 * Menyimpan metode bayar yang diaktifkan + data QRIS/rekening.
 * @param {string} storeId
 * @param {{
 *   metodeAktif: {tunai: boolean, qris: boolean, transfer: boolean},
 *   qrisUrl?: string, namaMerchant?: string,
 *   bank?: string, noRekening?: string, atasNama?: string
 * }} input
 */
export async function saveStorePaymentSettings(storeId, input) {
  const { metodeAktif, qrisUrl, namaMerchant, bank, noRekening, atasNama } = input;

  for (const key of Object.keys(metodeAktif || {})) {
    if (!PAYMENT_METHODS.includes(key)) throw new Error(`Metode bayar tidak dikenal: ${key}`);
  }
  if (metodeAktif?.qris && !qrisUrl) {
    throw new Error('Unggah gambar QRIS dulu sebelum mengaktifkan QRIS.');
  }
  if (metodeAktif?.transfer && !(bank && noRekening && atasNama)) {
    throw new Error('Lengkapi bank, nomor rekening, dan atas nama sebelum mengaktifkan transfer.');
  }

  const { error: infoErr } = await supabase
    .from('store_payment_info')
    .upsert(
      {
        store_id: storeId,
        qris_url: qrisUrl ?? null,
        nama_merchant: namaMerchant ?? null,
        bank: bank ?? null,
        no_rekening: noRekening ?? null,
        atas_nama: atasNama ?? null,
      },
      { onConflict: 'store_id' }
    );
  if (infoErr) throw infoErr;

  const { error: storeErr } = await supabase
    .from('stores')
    .update({ metode_bayar_aktif: metodeAktif })
    .eq('id', storeId);
  if (storeErr) throw storeErr;
}

// ---------------------------------------------------------------------------
// Pelanggan: unggah bukti bayar (Riwayat, 4.8)
// ---------------------------------------------------------------------------

/**
 * Mengunggah foto bukti ke bucket privat, lalu memanggil RPC submit_payment_proof
 * (status bayar -> waiting_confirmation). Boleh diulang setelah bukti ditolak.
 */
export async function uploadPaymentProof(orderId, file) {
  if (!file) throw new Error('Foto bukti bayar belum dipilih.');
  if (!ALLOWED_IMAGE_TYPES.includes(file.type)) {
    throw new Error('Format bukti harus JPG, PNG, atau WebP.');
  }
  if (file.size > MAX_IMAGE_BYTES) throw new Error('Ukuran bukti maksimal 2 MB.');

  const path = `${orderId}/${Date.now()}.${EXT_BY_TYPE[file.type]}`;

  const { error: uploadErr } = await supabase.storage
    .from(proofBucket())
    .upload(path, file, { cacheControl: '3600', upsert: false, contentType: file.type });
  if (uploadErr) throw uploadErr;

  const { data, error } = await supabase.rpc('submit_payment_proof', {
    p_order_id: orderId,
    p_bukti_path: path,
  });
  if (error) throw error;
  return data;
}

/** Tautan sementara untuk melihat bukti (bucket privat). Berlaku 5 menit secara default. */
export async function getPaymentProofUrl(buktiPath, expiresInSeconds = 300) {
  const { data, error } = await supabase.storage
    .from(proofBucket())
    .createSignedUrl(buktiPath, expiresInSeconds);

  if (error) throw error;
  return data.signedUrl;
}

// ---------------------------------------------------------------------------
// Pemilik / kasir: konfirmasi atau tolak (Pesanan masuk, 4.11)
// ---------------------------------------------------------------------------

/** Konfirmasi lunas. Berlaku untuk tunai, QRIS, dan transfer. */
export async function confirmPayment(orderId) {
  const { data, error } = await supabase.rpc('confirm_payment', { p_order_id: orderId });
  if (error) throw error;
  return data;
}

/** Tolak bukti bayar; alasan wajib (maks 200 karakter), pelanggan bisa mengunggah ulang. */
export async function rejectPaymentProof(orderId, alasan) {
  const { data, error } = await supabase.rpc('reject_payment_proof', {
    p_order_id: orderId,
    p_alasan: alasan,
  });
  if (error) throw error;
  return data;
}

/**
 * @deprecated Gunakan confirmPayment(). Nama lama dipertahankan agar kode lama tidak patah.
 */
export async function markCashPaymentPaid(orderId) {
  return confirmPayment(orderId);
}
