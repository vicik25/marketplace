/**
 * helpers.js - utilitas murni (tanpa akses database)
 * Penanggung jawab : Semua anggota
 * Nomor WhatsApp, email semu, jam buka, dan konstanta gambar.
 */

export const INTERNAL_EMAIL_DOMAIN = 'lapakkita.app';
export const ALLOWED_IMAGE_TYPES = ['image/jpeg', 'image/png', 'image/webp'];
export const MAX_IMAGE_BYTES = 2 * 1024 * 1024; // 2 MB

/**
 * Menormalisasi nomor WhatsApp Indonesia ke format 62... (contoh: 0812... -> 62812...).
 * @param {string} raw
 * @returns {string}
 */
export function normalizeWaNumber(raw) {
  if (typeof raw !== 'string') {
    throw new Error('Nomor WhatsApp wajib diisi.');
  }

  let digits = raw.replace(/[^0-9]/g, '');
  if (!digits) {
    throw new Error('Nomor WhatsApp tidak boleh kosong.');
  }

  if (digits.startsWith('620')) {
    digits = '62' + digits.slice(3);
  } else if (digits.startsWith('0')) {
    digits = '62' + digits.slice(1);
  } else if (digits.startsWith('8')) {
    digits = '62' + digits;
  }

  if (!/^62[0-9]{8,13}$/.test(digits)) {
    throw new Error('Format nomor WhatsApp tidak valid (gunakan nomor Indonesia, mis. 081234567890).');
  }

  return digits;
}

/**
 * Mengonversi nomor WhatsApp menjadi email internal tanpa OTP untuk Supabase Auth.
 * @param {string} noWa
 * @returns {string}
 */
export function waToInternalEmail(noWa) {
  const normalized = normalizeWaNumber(noWa);
  return `${normalized}@${INTERNAL_EMAIL_DOMAIN}`;
}

/**
 * Mengecek apakah jam buka JSONB (hari "0".."6") sedang buka pada waktu tertentu (Asia/Jakarta).
 * @param {Record<string, {open: string, close: string, closed: boolean}>} jamBuka
 * @param {Date} [atDate]
 * @returns {boolean}
 */
export function isStoreOpenNow(jamBuka, atDate = new Date()) {
  if (!jamBuka || typeof jamBuka !== 'object') return false;

  const parts = new Intl.DateTimeFormat('en-US', {
    timeZone: 'Asia/Jakarta',
    weekday: 'short',
    hour: '2-digit',
    minute: '2-digit',
    hour12: false,
  }).formatToParts(atDate);

  const map = Object.fromEntries(parts.map((p) => [p.type, p.value]));
  const dowMap = { Sun: '0', Mon: '1', Tue: '2', Wed: '3', Thu: '4', Fri: '5', Sat: '6' };
  const dayKey = dowMap[map.weekday];
  const dayCfg = jamBuka[dayKey];

  if (!dayCfg || dayCfg.closed || !dayCfg.open || !dayCfg.close) return false;

  const cur = `${map.hour === '24' ? '00' : map.hour}:${map.minute}`;
  if (dayCfg.open <= dayCfg.close) {
    return cur >= dayCfg.open && cur <= dayCfg.close;
  }
  return cur >= dayCfg.open || cur <= dayCfg.close;
}
