import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { SUPABASE_CONFIG } from './config.js';

/**
 * Memeriksa apakah konfigurasi Supabase sudah diisi dengan benar.
 * @returns {boolean}
 */
export function isSupabaseConfigured() {
  return Boolean(
    SUPABASE_CONFIG?.url &&
    SUPABASE_CONFIG?.anonKey &&
    !SUPABASE_CONFIG.url.includes('YOUR-PROJECT-REF') &&
    !SUPABASE_CONFIG.anonKey.includes('YOUR-SUPABASE-ANON-KEY')
  );
}

/**
 * Mengembalikan konfigurasi Supabase (termasuk nama bucket media).
 */
export function getSupabaseConfig() {
  return SUPABASE_CONFIG;
}

/**
 * Instance tunggal Supabase Client yang kompatibel dengan HTML/CSS/JS vanilla (ES Modules).
 */
export const supabase = createClient(SUPABASE_CONFIG.url, SUPABASE_CONFIG.anonKey, {
  auth: {
    persistSession: true,
    autoRefreshToken: true,
    detectSessionInUrl: true,
  },
});
