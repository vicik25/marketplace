/**
 * reports.js - laporan dan biaya
 * Penanggung jawab : Anggota C
 * Laporan real-time (RPC get_report) dan biaya operasional.
 */
import { supabase } from '../supabaseClient.js';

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
