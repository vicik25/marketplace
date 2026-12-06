/**
 * api.js - pintu masuk tunggal ke seluruh fungsi backend.
 *
 * Frontend cukup:  import { createOrder, getReport } from '../backend/api.js';
 * Isinya dipecah per area tanggung jawab di folder backend/api/:
 *
 *   helpers.js        utilitas murni (nomor WA, jam buka)         semua
 *   auth.js           daftar, masuk, sesi, profil                  A, B
 *   marketplace.js    foodcourt, daftar toko, halaman toko         A
 *   orders.js         checkout, riwayat, ulasan                    A
 *   payments.js       QRIS/transfer: bukti, konfirmasi, tolak      A, B
 *   owner.js          PIN, produk, POS, papan pesanan, pesan cepat B
 *   media.js          unggah logo, banner, produk, QRIS            B
 *   reports.js        laporan dan biaya                            C
 *   notifications.js  notifikasi dan Realtime                     A, B, C
 */
export * from './api/helpers.js';
export * from './api/auth.js';
export * from './api/marketplace.js';
export * from './api/orders.js';
export * from './api/payments.js';
export * from './api/owner.js';
export * from './api/media.js';
export * from './api/reports.js';
export * from './api/notifications.js';
