/**
 * Template konfigurasi Supabase untuk LapakKita.
 * Salin file ini menjadi `backend/config.js` lalu isi dengan kredensial proyek Supabase Anda.
 */
export const SUPABASE_CONFIG = {
  url: 'https://YOUR-PROJECT-REF.supabase.co',
  anonKey: 'YOUR-SUPABASE-ANON-KEY',
  mediaBucket: 'lapakkita-media',                     // publik: logo, banner, foto menu, QRIS
  paymentProofBucket: 'lapakkita-payment-proofs',     // PRIVAT: bukti bayar
};
