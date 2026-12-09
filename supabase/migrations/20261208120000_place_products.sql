-- ============================================================
-- MIGRATION: place_products (Katalog produk/menu terpisah dari foto tempat)
-- Deskripsi: Memisahkan foto & data produk/menu dari galeri foto tempat
--   (places.image_urls).
--   * place_products : item produk/menu milik sebuah place
--   * RLS            : publik baca produk milik place verified;
--                      owner place & admin boleh kelola.
-- Jalankan via: supabase db push (atau paste di Supabase SQL Editor)
-- ============================================================

BEGIN;

CREATE TABLE IF NOT EXISTS public.place_products (
  id           BIGSERIAL PRIMARY KEY,
  place_id     BIGINT      NOT NULL REFERENCES public.places(id) ON DELETE CASCADE,
  name         TEXT        NOT NULL,
  price        INTEGER,
  description  TEXT,
  image_url    TEXT,
  is_available BOOLEAN     NOT NULL DEFAULT TRUE,
  sort_order   INTEGER     NOT NULL DEFAULT 0,
  created_at   TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at   TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS place_products_place_idx
  ON public.place_products (place_id, sort_order ASC, id ASC);

ALTER TABLE public.place_products ENABLE ROW LEVEL SECURITY;

-- SELECT: publik boleh melihat produk dari tempat yang sudah verified
DROP POLICY IF EXISTS "place_products_select_public" ON public.place_products;
CREATE POLICY "place_products_select_public"
  ON public.place_products FOR SELECT
  TO anon, authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.places p
      WHERE p.id = place_id
        AND p.verification_status = 'verified'
    )
  );

-- SELECT: owner tempat boleh melihat produk tempat miliknya (termasuk pending)
DROP POLICY IF EXISTS "place_products_select_owner" ON public.place_products;
CREATE POLICY "place_products_select_owner"
  ON public.place_products FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.places p
      WHERE p.id = place_id
        AND p.owner_id = auth.uid()
    )
  );

-- SELECT: admin & superadmin lihat semua
DROP POLICY IF EXISTS "place_products_select_admin" ON public.place_products;
CREATE POLICY "place_products_select_admin"
  ON public.place_products FOR SELECT
  TO authenticated
  USING (public.is_admin());

-- INSERT: owner tempat & admin
DROP POLICY IF EXISTS "place_products_insert_owner_or_admin" ON public.place_products;
CREATE POLICY "place_products_insert_owner_or_admin"
  ON public.place_products FOR INSERT
  TO authenticated
  WITH CHECK (
    public.is_admin()
    OR EXISTS (
      SELECT 1 FROM public.places p
      WHERE p.id = place_id
        AND p.owner_id = auth.uid()
    )
  );

-- UPDATE: owner tempat & admin
DROP POLICY IF EXISTS "place_products_update_owner_or_admin" ON public.place_products;
CREATE POLICY "place_products_update_owner_or_admin"
  ON public.place_products FOR UPDATE
  TO authenticated
  USING (
    public.is_admin()
    OR EXISTS (
      SELECT 1 FROM public.places p
      WHERE p.id = place_id
        AND p.owner_id = auth.uid()
    )
  )
  WITH CHECK (
    public.is_admin()
    OR EXISTS (
      SELECT 1 FROM public.places p
      WHERE p.id = place_id
        AND p.owner_id = auth.uid()
    )
  );

-- DELETE: owner tempat & admin
DROP POLICY IF EXISTS "place_products_delete_owner_or_admin" ON public.place_products;
CREATE POLICY "place_products_delete_owner_or_admin"
  ON public.place_products FOR DELETE
  TO authenticated
  USING (
    public.is_admin()
    OR EXISTS (
      SELECT 1 FROM public.places p
      WHERE p.id = place_id
        AND p.owner_id = auth.uid()
    )
  );

COMMIT;
