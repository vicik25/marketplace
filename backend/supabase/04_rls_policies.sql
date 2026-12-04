-- ============================================================================
-- LapakKita - 04_rls_policies.sql
-- Kebijakan Row Level Security (RLS) untuk anon, customer, owner, dan admin
-- ============================================================================

SET search_path TO public, extensions;

-- Aktifkan RLS di seluruh 16 tabel inti
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.venues ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.stores ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.store_secrets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.products ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_costs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.store_tables ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.table_bookings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_item_costs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.reviews ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.expenses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.push_tokens ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;

-- ----------------------------------------------------------------------------
-- 1. profiles
-- ----------------------------------------------------------------------------
DROP POLICY IF EXISTS "profiles_select_own_or_admin" ON public.profiles;
CREATE POLICY "profiles_select_own_or_admin"
  ON public.profiles FOR SELECT
  TO authenticated
  USING (id = auth.uid() OR public.is_admin());

DROP POLICY IF EXISTS "profiles_update_own" ON public.profiles;
CREATE POLICY "profiles_update_own"
  ON public.profiles FOR UPDATE
  TO authenticated
  USING (id = auth.uid())
  WITH CHECK (id = auth.uid());

-- ----------------------------------------------------------------------------
-- 2. venues (dibaca publik/owner/customer, dikelola penuh oleh admin)
-- ----------------------------------------------------------------------------
DROP POLICY IF EXISTS "venues_select_all" ON public.venues;
CREATE POLICY "venues_select_all"
  ON public.venues FOR SELECT
  TO anon, authenticated
  USING (true);

DROP POLICY IF EXISTS "venues_admin_insert" ON public.venues;
CREATE POLICY "venues_admin_insert"
  ON public.venues FOR INSERT
  TO authenticated
  WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS "venues_admin_update" ON public.venues;
CREATE POLICY "venues_admin_update"
  ON public.venues FOR UPDATE
  TO authenticated
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS "venues_admin_delete" ON public.venues;
CREATE POLICY "venues_admin_delete"
  ON public.venues FOR DELETE
  TO authenticated
  USING (public.is_admin());

-- ----------------------------------------------------------------------------
-- 3. stores
-- ----------------------------------------------------------------------------
DROP POLICY IF EXISTS "stores_select_policy" ON public.stores;
CREATE POLICY "stores_select_policy"
  ON public.stores FOR SELECT
  TO anon, authenticated
  USING (
    (mode_toko = 'public' AND status_verifikasi = 'approved')
    OR owner_id = auth.uid()
    OR public.is_admin()
  );

DROP POLICY IF EXISTS "stores_insert_owner" ON public.stores;
CREATE POLICY "stores_insert_owner"
  ON public.stores FOR INSERT
  TO authenticated
  WITH CHECK (owner_id = auth.uid());

DROP POLICY IF EXISTS "stores_update_owner_or_admin" ON public.stores;
CREATE POLICY "stores_update_owner_or_admin"
  ON public.stores FOR UPDATE
  TO authenticated
  USING (owner_id = auth.uid() OR public.is_admin())
  WITH CHECK (owner_id = auth.uid() OR public.is_admin());

-- ----------------------------------------------------------------------------
-- 4. store_secrets (diblokir untuk akses langsung; hanya via RPC server)
-- ----------------------------------------------------------------------------
-- Tidak ada policy SELECT/INSERT/UPDATE/DELETE -> otomatis ditolak untuk semua role client.

-- ----------------------------------------------------------------------------
-- 5. products
-- ----------------------------------------------------------------------------
DROP POLICY IF EXISTS "products_select_policy" ON public.products;
CREATE POLICY "products_select_policy"
  ON public.products FOR SELECT
  TO anon, authenticated
  USING (
    (
      aktif = true
      AND EXISTS (
        SELECT 1 FROM public.stores s
        WHERE s.id = products.store_id
          AND s.mode_toko = 'public'
          AND s.status_verifikasi = 'approved'
      )
    )
    OR EXISTS (
      SELECT 1 FROM public.stores s
      WHERE s.id = products.store_id AND s.owner_id = auth.uid()
    )
    OR public.is_admin()
  );

DROP POLICY IF EXISTS "products_owner_insert" ON public.products;
CREATE POLICY "products_owner_insert"
  ON public.products FOR INSERT
  TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.stores s
      WHERE s.id = products.store_id AND s.owner_id = auth.uid()
    )
  );

DROP POLICY IF EXISTS "products_owner_update" ON public.products;
CREATE POLICY "products_owner_update"
  ON public.products FOR UPDATE
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.stores s
      WHERE s.id = products.store_id AND s.owner_id = auth.uid()
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.stores s
      WHERE s.id = products.store_id AND s.owner_id = auth.uid()
    )
  );

DROP POLICY IF EXISTS "products_owner_delete" ON public.products;
CREATE POLICY "products_owner_delete"
  ON public.products FOR DELETE
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.stores s
      WHERE s.id = products.store_id AND s.owner_id = auth.uid()
    )
  );

-- ----------------------------------------------------------------------------
-- 6. product_costs (HPP hanya pemilik toko terkait; admin & pelanggan ditolak)
-- ----------------------------------------------------------------------------
DROP POLICY IF EXISTS "product_costs_owner_all" ON public.product_costs;
CREATE POLICY "product_costs_owner_all"
  ON public.product_costs FOR ALL
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.stores s
      WHERE s.id = product_costs.store_id AND s.owner_id = auth.uid()
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.stores s
      WHERE s.id = product_costs.store_id AND s.owner_id = auth.uid()
    )
  );

-- ----------------------------------------------------------------------------
-- 7. store_tables (dibaca semua; dikelola pemilik utk tokonya / admin utk venue)
-- ----------------------------------------------------------------------------
DROP POLICY IF EXISTS "store_tables_select_all" ON public.store_tables;
CREATE POLICY "store_tables_select_all"
  ON public.store_tables FOR SELECT
  TO anon, authenticated
  USING (
    (
      aktif = true
      AND (
        venue_id IS NOT NULL
        OR EXISTS (
          SELECT 1 FROM public.stores s
          WHERE s.id = store_tables.store_id
            AND s.mode_toko = 'public'
            AND s.status_verifikasi = 'approved'
        )
      )
    )
    OR (
      store_id IS NOT NULL AND EXISTS (
        SELECT 1 FROM public.stores s
        WHERE s.id = store_tables.store_id AND s.owner_id = auth.uid()
      )
    )
    OR public.is_admin()
  );

DROP POLICY IF EXISTS "store_tables_owner_manage" ON public.store_tables;
CREATE POLICY "store_tables_owner_manage"
  ON public.store_tables FOR ALL
  TO authenticated
  USING (
    store_id IS NOT NULL
    AND venue_id IS NULL
    AND EXISTS (
      SELECT 1 FROM public.stores s
      WHERE s.id = store_tables.store_id AND s.owner_id = auth.uid()
    )
  )
  WITH CHECK (
    store_id IS NOT NULL
    AND venue_id IS NULL
    AND EXISTS (
      SELECT 1 FROM public.stores s
      WHERE s.id = store_tables.store_id AND s.owner_id = auth.uid()
    )
  );

DROP POLICY IF EXISTS "store_tables_admin_manage_venue" ON public.store_tables;
CREATE POLICY "store_tables_admin_manage_venue"
  ON public.store_tables FOR ALL
  TO authenticated
  USING (public.is_admin() AND venue_id IS NOT NULL AND store_id IS NULL)
  WITH CHECK (public.is_admin() AND venue_id IS NOT NULL AND store_id IS NULL);

-- ----------------------------------------------------------------------------
-- 8. table_bookings (ketersediaan slot lewat RPC get_available_tables)
-- ----------------------------------------------------------------------------
DROP POLICY IF EXISTS "table_bookings_select_policy" ON public.table_bookings;
CREATE POLICY "table_bookings_select_policy"
  ON public.table_bookings FOR SELECT
  TO authenticated
  USING (
    customer_id = auth.uid()
    OR public.is_admin()
    OR EXISTS (
      SELECT 1 FROM public.store_tables st
      JOIN public.stores s ON s.id = st.store_id
      WHERE st.id = table_bookings.table_id AND s.owner_id = auth.uid()
    )
    OR EXISTS (
      SELECT 1 FROM public.orders o
      JOIN public.stores s ON s.id = o.store_id
      WHERE o.booking_id = table_bookings.id AND s.owner_id = auth.uid()
    )
  );

-- ----------------------------------------------------------------------------
-- 9. orders (pelanggan lihat miliknya; pemilik lihat tokonya; admin tidak melihat)
-- ----------------------------------------------------------------------------
DROP POLICY IF EXISTS "orders_select_customer_or_owner" ON public.orders;
CREATE POLICY "orders_select_customer_or_owner"
  ON public.orders FOR SELECT
  TO authenticated
  USING (
    customer_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.stores s
      WHERE s.id = orders.store_id AND s.owner_id = auth.uid()
    )
  );

-- ----------------------------------------------------------------------------
-- 10. order_items
-- ----------------------------------------------------------------------------
DROP POLICY IF EXISTS "order_items_select_customer_or_owner" ON public.order_items;
CREATE POLICY "order_items_select_customer_or_owner"
  ON public.order_items FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.orders o
      LEFT JOIN public.stores s ON s.id = o.store_id
      WHERE o.id = order_items.order_id
        AND (o.customer_id = auth.uid() OR s.owner_id = auth.uid())
    )
  );

-- ----------------------------------------------------------------------------
-- 11. order_item_costs (HPP transaksi hanya untuk pemilik toko)
-- ----------------------------------------------------------------------------
DROP POLICY IF EXISTS "order_item_costs_select_owner" ON public.order_item_costs;
CREATE POLICY "order_item_costs_select_owner"
  ON public.order_item_costs FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.stores s
      WHERE s.id = order_item_costs.store_id AND s.owner_id = auth.uid()
    )
  );

-- ----------------------------------------------------------------------------
-- 12. payments
-- ----------------------------------------------------------------------------
DROP POLICY IF EXISTS "payments_select_customer_or_owner" ON public.payments;
CREATE POLICY "payments_select_customer_or_owner"
  ON public.payments FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.orders o
      LEFT JOIN public.stores s ON s.id = o.store_id
      WHERE o.id = payments.order_id
        AND (o.customer_id = auth.uid() OR s.owner_id = auth.uid())
    )
  );

-- ----------------------------------------------------------------------------
-- 13. reviews
-- ----------------------------------------------------------------------------
DROP POLICY IF EXISTS "reviews_select_policy" ON public.reviews;
CREATE POLICY "reviews_select_policy"
  ON public.reviews FOR SELECT
  TO anon, authenticated
  USING (
    disembunyikan = false
    OR customer_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.stores s
      WHERE s.id = reviews.store_id AND s.owner_id = auth.uid()
    )
    OR public.is_admin()
  );

DROP POLICY IF EXISTS "reviews_insert_customer" ON public.reviews;
CREATE POLICY "reviews_insert_customer"
  ON public.reviews FOR INSERT
  TO authenticated
  WITH CHECK (customer_id = auth.uid());

DROP POLICY IF EXISTS "reviews_admin_moderate" ON public.reviews;
CREATE POLICY "reviews_admin_moderate"
  ON public.reviews FOR UPDATE
  TO authenticated
  USING (public.is_admin())
  WITH CHECK (public.is_admin());

-- ----------------------------------------------------------------------------
-- 14. expenses (biaya operasional hanya untuk pemilik toko terkait)
-- ----------------------------------------------------------------------------
DROP POLICY IF EXISTS "expenses_owner_all" ON public.expenses;
CREATE POLICY "expenses_owner_all"
  ON public.expenses FOR ALL
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.stores s
      WHERE s.id = expenses.store_id AND s.owner_id = auth.uid()
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.stores s
      WHERE s.id = expenses.store_id AND s.owner_id = auth.uid()
    )
  );

-- ----------------------------------------------------------------------------
-- 15. push_tokens (hanya milik user bersangkutan)
-- ----------------------------------------------------------------------------
DROP POLICY IF EXISTS "push_tokens_own_all" ON public.push_tokens;
CREATE POLICY "push_tokens_own_all"
  ON public.push_tokens FOR ALL
  TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

-- ----------------------------------------------------------------------------
-- 16. notifications (hanya milik user bersangkutan)
-- ----------------------------------------------------------------------------
DROP POLICY IF EXISTS "notifications_own_select" ON public.notifications;
CREATE POLICY "notifications_own_select"
  ON public.notifications FOR SELECT
  TO authenticated
  USING (user_id = auth.uid());

DROP POLICY IF EXISTS "notifications_own_update" ON public.notifications;
CREATE POLICY "notifications_own_update"
  ON public.notifications FOR UPDATE
  TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());
