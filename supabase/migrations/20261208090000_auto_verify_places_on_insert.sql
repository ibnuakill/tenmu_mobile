-- ============================================================================
-- AUTO-APPROVE TEMPAT OWNER (tanpa verifikasi manual admin)
-- ----------------------------------------------------------------------------
-- Kondisi sebelumnya (trigger `trg_set_place_verification`):
--   role = 'superadmin'  -> verification_status = 'verified'
--   selain itu (owner)   -> verification_status = 'pending'  <-- antrean admin
--
-- Sesudah: insert oleh role 'owner' DAN 'superadmin' langsung 'verified',
-- jadi tempat milik owner tampil di beranda tanpa di-approve satu per satu.
--
-- Catatan: kolom `verification_status` di tabel places punya DEFAULT 'pending',
-- tapi DEFAULT itu tidak pernah dipakai karena trigger BEFORE INSERT selalu
-- menimpa nilainya. Jadi SATU-SATUNYA saklar auto-approve ada di fungsi ini.
-- ============================================================================

CREATE OR REPLACE FUNCTION public.set_place_verification_status()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  -- Owner dan superadmin langsung terverifikasi.
  -- User biasa tetap 'pending' (dan policy insert memang hanya untuk owner).
  IF EXISTS (
    SELECT 1 FROM public.profiles
    WHERE id = auth.uid()
      AND role IN ('owner', 'superadmin')
  ) THEN
    NEW.verification_status := 'verified';
    NEW.verified_at := NOW();
    NEW.verified_by := auth.uid();
  ELSE
    NEW.verification_status := 'pending';
    NEW.verified_at := NULL;
    NEW.verified_by := NULL;
  END IF;
  RETURN NEW;
END;
$$;

-- Sinkronkan tempat lama yang masih menggantung di antrean verifikasi.
UPDATE public.places
SET verification_status = 'verified',
    verified_at = COALESCE(verified_at, NOW()),
    verified_by = COALESCE(verified_by, owner_id)
WHERE verification_status = 'pending';

-- ============================================================================
-- ROLLBACK (kembali ke verifikasi manual admin)
--   Ganti kondisi role menjadi role IN ('superadmin') saja lewat
--   ALTER FUNCTION, atau jalankan ulang supabase/owner_needs_verification.sql.
-- ============================================================================