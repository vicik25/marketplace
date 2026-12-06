/**
 * auth.js - akun dan sesi
 * Penanggung jawab : Anggota A (daftar/masuk pelanggan), B (daftar pemilik)
 * Daftar, masuk, keluar, dan profil. Login memakai nomor WA + sandi tanpa OTP.
 */
import { supabase } from '../supabaseClient.js';
import { INTERNAL_EMAIL_DOMAIN, normalizeWaNumber, waToInternalEmail } from './helpers.js';

/**
 * Mendaftar sebagai Pelanggan (nama + nomor WA + kata sandi).
 * Trigger DB `on_auth_user_created` otomatis membuat baris di `profiles`.
 */
export async function signUpCustomer({ nama, noWa, password }) {
  const cleanNama = (nama || '').trim();
  if (!cleanNama) throw new Error('Nama lengkap wajib diisi.');
  if (!password || password.length < 8) {
    throw new Error('Kata sandi minimal 8 karakter.');
  }

  const normalizedWa = normalizeWaNumber(noWa);
  const email = `${normalizedWa}@${INTERNAL_EMAIL_DOMAIN}`;

  const { data, error } = await supabase.auth.signUp({
    email,
    password,
    options: {
      data: {
        nama: cleanNama,
        no_wa: normalizedWa,
      },
    },
  });

  if (error) throw error;
  if (!data.session) {
    throw new Error('Akun dibuat, namun sesi belum aktif. Pastikan opsi "Confirm email" dimatikan di Supabase Auth Settings.');
  }

  return data;
}

/**
 * Mendaftar akun baru lalu langsung membuat profil Pemilik + Toko via RPC `register_owner`.
 */
export async function signUpOwner({ nama, noWa, password, storeData }) {
  const cleanNama = (nama || '').trim();
  if (!cleanNama) throw new Error('Nama lengkap wajib diisi.');
  if (!password || password.length < 8) {
    throw new Error('Kata sandi minimal 8 karakter.');
  }

  const normalizedWa = normalizeWaNumber(noWa);
  const email = `${normalizedWa}@${INTERNAL_EMAIL_DOMAIN}`;

  const { data: authData, error: authError } = await supabase.auth.signUp({
    email,
    password,
    options: {
      data: {
        nama: cleanNama,
        no_wa: normalizedWa,
      },
    },
  });

  if (authError) throw authError;
  if (!authData.session) {
    throw new Error('Akun dibuat, namun sesi belum aktif. Pastikan opsi "Confirm email" dimatikan di Supabase Auth Settings.');
  }

  if (storeData) {
    const store = await registerOwner({ nama: cleanNama, noWa: normalizedWa, storeData });
    return { ...authData, store };
  }

  return authData;
}

/**
 * Memanggil RPC `register_owner` (berguna untuk langkah 2 setup profil toko setelah daftar).
 */
export async function registerOwner({ nama, noWa, storeData }) {
  const normalizedWa = normalizeWaNumber(noWa);
  const { data, error } = await supabase.rpc('register_owner', {
    p_nama: nama,
    p_no_wa: normalizedWa,
    p_store_data: storeData,
  });

  if (error) throw error;
  return data;
}

/**
 * Masuk menggunakan nomor WhatsApp dan kata sandi.
 */
export async function signInWithWa({ noWa, password }) {
  const email = waToInternalEmail(noWa);
  const { data, error } = await supabase.auth.signInWithPassword({
    email,
    password,
  });

  if (error) throw error;
  return data;
}

export async function signOut() {
  const { error } = await supabase.auth.signOut();
  if (error) throw error;
}

export async function getSession() {
  const { data, error } = await supabase.auth.getSession();
  if (error) throw error;
  return data.session;
}

/**
 * Mengambil profil user saat ini beserta tokonya jika role = 'owner'.
 */
export async function getCurrentProfile() {
  const session = await getSession();
  if (!session?.user) return null;

  const { data: profile, error } = await supabase
    .from('profiles')
    .select('*')
    .eq('id', session.user.id)
    .single();

  if (error) throw error;

  let store = null;
  if (profile.role === 'owner') {
    const { data: storeData } = await supabase
      .from('stores')
      .select('*')
      .eq('owner_id', profile.id)
      .maybeSingle();
    store = storeData || null;
  }

  return { ...profile, store };
}
