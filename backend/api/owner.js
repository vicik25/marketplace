/**
 * owner.js - operasional toko
 * Penanggung jawab : Anggota B
 * PIN kasir, produk dan HPP, POS, papan pesanan, dan pesan cepat.
 */
import { supabase } from '../supabaseClient.js';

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
      payments(id, metode, nominal, status, paid_at, bukti_path, bukti_diunggah_at, alasan_bukti_ditolak, dikonfirmasi_at),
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

/**
 * Pesan cepat ke pelanggan (RPC send_quick_message), maks 100 karakter.
 * @param {string} storeId
 * @param {string} pesan
 * @param {string|null} orderId  kosong = kirim ke SEMUA pesanan aktif toko
 * @returns {Promise<number>} jumlah notifikasi yang dibuat
 */
export async function sendQuickMessage(storeId, pesan, orderId = null) {
  const { data, error } = await supabase.rpc('send_quick_message', {
    p_store_id: storeId,
    p_pesan: pesan,
    p_order_id: orderId,
  });

  if (error) throw error;
  return data;
}
