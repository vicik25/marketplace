/**
 * media.js - unggah gambar publik (logo, banner, produk, QRIS)
 * Penanggung jawab : Anggota B
 * Bucket publik lapakkita-media. Bukti bayar TIDAK di sini (lihat payments.js).
 */
import { supabase, getSupabaseConfig } from '../supabaseClient.js';
import { ALLOWED_IMAGE_TYPES, MAX_IMAGE_BYTES } from './helpers.js';

/**
 * Mengunggah gambar ke bucket `lapakkita-media` (maks 2 MB, JPG/PNG/WebP)
 * dan mengembalikan URL publiknya.
 * @param {string} storagePath Contoh: `stores/${storeId}/logo.png`
 * @param {File|Blob} file
 * @returns {Promise<string>}
 */
export async function uploadMedia(storagePath, file) {
  if (!file) throw new Error('File gambar tidak ditemukan.');
  if (!ALLOWED_IMAGE_TYPES.includes(file.type)) {
    throw new Error('Format gambar harus JPG, PNG, atau WebP.');
  }
  if (file.size > MAX_IMAGE_BYTES) {
    throw new Error('Ukuran gambar maksimal 2 MB.');
  }

  const { mediaBucket } = getSupabaseConfig();
  const { error: uploadErr } = await supabase.storage
    .from(mediaBucket)
    .upload(storagePath, file, {
      cacheControl: '3600',
      upsert: true,
      contentType: file.type,
    });

  if (uploadErr) throw uploadErr;

  const { data } = supabase.storage.from(mediaBucket).getPublicUrl(storagePath);
  return data.publicUrl;
}

/**
 * Unggah logo SEBELUM toko ada (saat mendaftar). Hasil URL-nya diberikan ke
 * register_owner; file berikutnya memakai folder stores/{store_id}/.
 * Lihat 12_review_fixes.sql, perbaikan 2.
 */
export async function uploadPreRegisterMedia(userId, fileName, file) {
  return uploadMedia(`owners/${userId}/${fileName}`, file);
}

/** Gambar QRIS toko: stores/{storeId}/qris.{ext}. Simpan URL-nya lewat saveStorePaymentSettings(). */
export async function uploadStoreQris(storeId, file) {
  const ext = { 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp' }[file?.type] || 'png';
  return uploadMedia(`stores/${storeId}/qris.${ext}`, file);
}
