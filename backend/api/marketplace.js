/**
 * marketplace.js - menjelajah kedai (boleh tanpa login)
 * Penanggung jawab : Anggota A
 * Foodcourt, daftar toko, halaman toko, dan ketersediaan meja.
 */
import { supabase } from '../supabaseClient.js';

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

  // Buang karakter yang bisa merusak sintaks filter .or(...) milik PostgREST
  const trimmed = search.replace(/[,()\\]/g, ' ').trim();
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
    // Lewat view agar nama pemberi ulasan terbaca pengunjung (lihat 12_review_fixes.sql)
    supabase
      .from('store_reviews_public')
      .select('id, order_id, rating, komentar, created_at, nama_pelanggan')
      .eq('store_id', store.id)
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
