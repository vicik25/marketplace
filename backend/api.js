import { supabase, getSupabaseConfig } from './supabaseClient.js';

const INTERNAL_EMAIL_DOMAIN = 'lapakkita.app';
const ALLOWED_IMAGE_TYPES = ['image/jpeg', 'image/png', 'image/webp'];
const MAX_IMAGE_BYTES = 2 * 1024 * 1024; // 2 MB

// ============================================================================
// Helper Nomor WhatsApp & Utilitas
// ============================================================================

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

// ============================================================================
// Autentikasi (Nomor WA + Kata Sandi tanpa OTP)
// ============================================================================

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

// ============================================================================
// Marketplace, Foodcourt, Toko, & Pemesanan Pelanggan
// ============================================================================

export async function fetchVenues() {
  const { data, error } = await supabase
    .from('venues')
    .select('*, stores(count)')
    .order('nama', { ascending: true });

  if (error) throw error;
  return data || [];
}

export async function fetchVenueDetail(slug) {
  const { data: venue, error: venueErr } = await supabase
    .from('venues')
    .select('*')
    .eq('slug', slug)
    .single();

  if (venueErr) throw venueErr;

  const { data: stores, error: storesErr } = await supabase
    .from('stores')
    .select('*')
    .eq('venue_id', venue.id)
    .eq('mode_toko', 'public')
    .eq('status_verifikasi', 'approved')
    .order('rating_avg', { ascending: false });

  if (storesErr) throw storesErr;
  return { venue, stores: stores || [] };
}

export async function fetchMarketplaceStores({
  search = '',
  kategori = 'all',
  sortBy = 'rating',
  page = 1,
  pageSize = 9,
} = {}) {
  let query = supabase
    .from('stores')
    .select('*, venues(id, nama, slug)', { count: 'exact' })
    .eq('mode_toko', 'public')
    .eq('status_verifikasi', 'approved');

  if (kategori && kategori !== 'all') {
    query = query.eq('kategori', kategori);
  }

  const trimmed = search.trim();
  if (trimmed) {
    query = query.or(`nama.ilike.%${trimmed}%,area.ilike.%${trimmed}%,deskripsi.ilike.%${trimmed}%`);
  }

  if (sortBy === 'newest') {
    query = query.order('created_at', { ascending: false });
  } else if (sortBy === 'az') {
    query = query.order('nama', { ascending: true });
  } else {
    query = query.order('rating_avg', { ascending: false }).order('rating_count', { ascending: false });
  }

  const from = (page - 1) * pageSize;
  const to = from + pageSize - 1;
  const { data, count, error } = await query.range(from, to);

  if (error) throw error;
  return { stores: data || [], total: count || 0 };
}

export async function fetchStoreDetail(slug) {
  const { data: store, error: storeErr } = await supabase
    .from('stores')
    .select('*, venues(id, nama, slug, alamat, maps_url)')
    .eq('slug', slug)
    .single();

  if (storeErr) throw storeErr;

  const [{ data: products, error: prodErr }, { data: reviews, error: revErr }] = await Promise.all([
    supabase
      .from('products')
      .select('*')
      .eq('store_id', store.id)
      .eq('aktif', true)
      .order('kategori', { ascending: true })
      .order('nama', { ascending: true }),
    supabase
      .from('reviews')
      .select('id, order_id, rating, komentar, created_at, profiles:customer_id(nama)')
      .eq('store_id', store.id)
      .eq('disembunyikan', false)
      .order('created_at', { ascending: false }),
  ]);

  if (prodErr) throw prodErr;
  if (revErr) throw revErr;

  return { store, products: products || [], reviews: reviews || [] };
}

export async function getAvailableTables(storeId, waktuMulaiIso = null) {
  const { data, error } = await supabase.rpc('get_available_tables', {
    p_store_id: storeId,
    p_waktu_mulai: waktuMulaiIso || new Date().toISOString(),
  });

  if (error) throw error;
  return data || [];
}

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
      payments(id, metode, nominal, status, gateway_ref, paid_at),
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

// ============================================================================
// Pemilik UMKM (Produk, HPP, Pesanan, Pengaturan, Laporan, Biaya, POS)
// ============================================================================

export async function setStorePin(storeId, pin) {
  const { data, error } = await supabase.rpc('set_store_pin', {
    p_store_id: storeId,
    p_pin: pin,
  });

  if (error) throw error;
  return data;
}

export async function verifyStorePin(storeId, pin) {
  const { data, error } = await supabase.rpc('verify_store_pin', {
    p_store_id: storeId,
    p_pin: pin,
  });

  if (error) throw error;
  return Boolean(data);
}

export async function fetchOwnerProducts(storeId) {
  const { data, error } = await supabase
    .from('products')
    .select('*, product_costs(hpp)')
    .eq('store_id', storeId)
    .order('created_at', { ascending: false });

  if (error) throw error;
  return (data || []).map((p) => ({
    ...p,
    hpp: p.product_costs?.hpp ?? null,
  }));
}

export async function saveProductWithCost(storeId, product, hpp) {
  const payload = {
    store_id: storeId,
    nama: product.nama.trim(),
    kategori: product.kategori.trim(),
    harga: Number(product.harga),
    stok: Number(product.stok),
    ambang_stok: Number(product.ambang_stok ?? 5),
    foto_url: product.foto_url,
    aktif: product.aktif ?? true,
  };

  let savedProduct;
  if (product.id) {
    const { data, error } = await supabase
      .from('products')
      .update(payload)
      .eq('id', product.id)
      .eq('store_id', storeId)
      .select()
      .single();
    if (error) throw error;
    savedProduct = data;
  } else {
    const { data, error } = await supabase
      .from('products')
      .insert(payload)
      .select()
      .single();
    if (error) throw error;
    savedProduct = data;
  }

  if (hpp !== undefined && hpp !== null && hpp !== '') {
    const { error: costErr } = await supabase
      .from('product_costs')
      .upsert(
        {
          product_id: savedProduct.id,
          store_id: storeId,
          hpp: Number(hpp),
        },
        { onConflict: 'product_id' }
      );
    if (costErr) throw costErr;
  }

  return savedProduct;
}

export async function createPosOrder({
  storeId,
  items,
  modeLayanan = 'dine_in',
  metodeBayar = 'tunai',
  uangDiterima = null,
  tableId = null,
  namaPelanggan = 'Pelanggan Kasir',
  catatan = null,
}) {
  const { data, error } = await supabase.rpc('create_pos_order', {
    p_store_id: storeId,
    p_items: items,
    p_mode_layanan: modeLayanan,
    p_metode_bayar: metodeBayar,
    p_uang_diterima: uangDiterima,
    p_table_id: tableId,
    p_nama_pelanggan: namaPelanggan,
    p_catatan: catatan,
  });

  if (error) throw error;
  return data;
}

export async function fetchStoreOrders(storeId) {
  const { data, error } = await supabase
    .from('orders')
    .select(`
      *,
      order_items(id, product_id, nama_snapshot, harga_snapshot, qty, subtotal),
      payments(id, metode, nominal, status, paid_at),
      table_bookings(id, table_id, store_tables(nomor))
    `)
    .eq('store_id', storeId)
    .order('created_at', { ascending: false });

  if (error) throw error;
  return data || [];
}

export async function updateOrderStatus(orderId, nextStatus, alasanTolak = null) {
  const { data, error } = await supabase.rpc('update_order_status', {
    p_order_id: orderId,
    p_next_status: nextStatus,
    p_alasan_tolak: alasanTolak,
  });

  if (error) throw error;
  return data;
}

export async function markCashPaymentPaid(orderId) {
  const { data, error } = await supabase.rpc('mark_cash_payment_paid', {
    p_order_id: orderId,
  });

  if (error) throw error;
  return data;
}

export async function getReport(storeId, startDate, endDate, sumber = 'all') {
  const { data, error } = await supabase.rpc('get_report', {
    p_store_id: storeId,
    p_start_date: startDate,
    p_end_date: endDate,
    p_sumber: sumber,
  });

  if (error) throw error;
  return data;
}

export async function fetchExpenses(storeId) {
  const { data, error } = await supabase
    .from('expenses')
    .select('*')
    .eq('store_id', storeId)
    .order('tanggal', { ascending: false });

  if (error) throw error;
  return data || [];
}

export async function createExpense(storeId, { nama, nominal, tanggal }) {
  const { data, error } = await supabase
    .from('expenses')
    .insert({
      store_id: storeId,
      nama: nama.trim(),
      nominal: Number(nominal),
      tanggal,
    })
    .select()
    .single();

  if (error) throw error;
  return data;
}

// ============================================================================
// Storage Media (Logo, Banner, Foto Produk)
// ============================================================================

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

// ============================================================================
// Notifikasi & Realtime
// ============================================================================

export async function registerPushToken(token, platform = 'web') {
  const session = await getSession();
  if (!session?.user) return null;

  const { data, error } = await supabase
    .from('push_tokens')
    .upsert(
      {
        user_id: session.user.id,
        token,
        platform,
        last_seen_at: new Date().toISOString(),
      },
      { onConflict: 'token' }
    )
    .select()
    .single();

  if (error) throw error;
  return data;
}

export async function fetchNotifications() {
  const session = await getSession();
  if (!session?.user) return [];

  const { data, error } = await supabase
    .from('notifications')
    .select('*')
    .eq('user_id', session.user.id)
    .order('created_at', { ascending: false })
    .limit(50);

  if (error) throw error;
  return data || [];
}

export async function markNotificationRead(notificationId) {
  const { error } = await supabase
    .from('notifications')
    .update({ sudah_dibaca: true })
    .eq('id', notificationId);

  if (error) throw error;
}

export function subscribeStoreOrders(storeId, onEvent) {
  return supabase
    .channel(`store-orders-${storeId}`)
    .on(
      'postgres_changes',
      {
        event: '*',
        schema: 'public',
        table: 'orders',
        filter: `store_id=eq.${storeId}`,
      },
      onEvent
    )
    .subscribe();
}

export function subscribeCustomerOrders(customerId, onEvent) {
  return supabase
    .channel(`customer-orders-${customerId}`)
    .on(
      'postgres_changes',
      {
        event: '*',
        schema: 'public',
        table: 'orders',
        filter: `customer_id=eq.${customerId}`,
      },
      onEvent
    )
    .subscribe();
}

export function subscribeNotifications(userId, onInsert) {
  return supabase
    .channel(`user-notifications-${userId}`)
    .on(
      'postgres_changes',
      {
        event: 'INSERT',
        schema: 'public',
        table: 'notifications',
        filter: `user_id=eq.${userId}`,
      },
      onInsert
    )
    .subscribe();
}
