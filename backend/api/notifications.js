/**
 * notifications.js - notifikasi dan Realtime
 * Penanggung jawab : Anggota A (terima), B (papan pesanan), C (FCM)
 * Isi notifikasi dicatat otomatis oleh database (10_notifications.sql).
 */
import { supabase } from '../supabaseClient.js';
import { getSession } from './auth.js';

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
