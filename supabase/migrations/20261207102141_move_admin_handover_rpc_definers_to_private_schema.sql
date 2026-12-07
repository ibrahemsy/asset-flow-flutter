-- Keep SECURITY DEFINER logic inside the non-exposed private schema.
-- Public RPCs are SECURITY INVOKER wrappers with narrowly granted execution.
CREATE OR REPLACE FUNCTION private.get_my_pending_admin_handover_internal()
RETURNS TABLE (
  request_id uuid,
  source_project_ref text,
  target_project_ref text,
  proposed_admin_email text,
  requested_at timestamptz
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_email text := lower(trim(COALESCE(auth.jwt()->>'email', '')));
BEGIN
  IF v_user_id IS NULL OR v_email = '' THEN
    RAISE EXCEPTION 'يجب تسجيل الدخول بحساب المدير المرشح' USING ERRCODE = '42501';
  END IF;
  RETURN QUERY
  SELECT h.id, h.source_project_ref, h.target_project_ref, h.proposed_admin_email, h.requested_at
  FROM private.admin_handover_requests AS h
  WHERE lower(h.proposed_admin_email) = v_email
    AND h.status = 'pending_new_admin_acceptance'
    AND (h.proposed_admin_id IS NULL OR h.proposed_admin_id = v_user_id)
  ORDER BY h.requested_at DESC
  LIMIT 1;
END;
$$;

CREATE OR REPLACE FUNCTION private.accept_admin_handover_internal(p_request_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_user_id uuid := auth.uid();
  v_email text := lower(trim(COALESCE(auth.jwt()->>'email', '')));
  v_handover_id uuid;
  v_current_admin_id uuid;
BEGIN
  IF v_user_id IS NULL OR v_email = '' THEN
    RAISE EXCEPTION 'يجب تسجيل الدخول بحساب المدير المرشح' USING ERRCODE = '42501';
  END IF;
  SELECT h.id, h.current_admin_id INTO v_handover_id, v_current_admin_id
  FROM private.admin_handover_requests AS h
  WHERE h.id = p_request_id
    AND lower(h.proposed_admin_email) = v_email
    AND h.status = 'pending_new_admin_acceptance'
    AND (h.proposed_admin_id IS NULL OR h.proposed_admin_id = v_user_id)
  FOR UPDATE;
  IF v_handover_id IS NULL THEN
    RAISE EXCEPTION 'طلب التسليم غير موجود أو لا يخص هذا الحساب أو لم يعد بانتظار القبول'
      USING ERRCODE = 'P0002';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM private.admin_assignments AS a
    WHERE a.user_id = v_current_admin_id
      AND a.is_primary_admin = true AND a.revoked_at IS NULL
  ) THEN
    RAISE EXCEPTION 'تم تغيير المدير الأساسي الحالي؛ يجب إنشاء طلب تسليم جديد'
      USING ERRCODE = '40001';
  END IF;
  UPDATE private.admin_handover_requests
  SET proposed_admin_id = v_user_id,
      new_admin_accepted_at = now(),
      status = 'approved',
      metadata = COALESCE(metadata, '{}'::jsonb) ||
        jsonb_build_object('accepted_by_email', v_email, 'accepted_at', now(), 'nominee_accepted', true)
  WHERE id = v_handover_id;
  RETURN v_handover_id;
END;
$$;

REVOKE ALL ON FUNCTION private.get_my_pending_admin_handover_internal() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION private.accept_admin_handover_internal(uuid) FROM PUBLIC, anon;
GRANT USAGE ON SCHEMA private TO authenticated;
GRANT EXECUTE ON FUNCTION private.get_my_pending_admin_handover_internal() TO authenticated;
GRANT EXECUTE ON FUNCTION private.accept_admin_handover_internal(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.get_my_pending_admin_handover()
RETURNS TABLE (
  request_id uuid,
  source_project_ref text,
  target_project_ref text,
  proposed_admin_email text,
  requested_at timestamptz
)
LANGUAGE sql
SECURITY INVOKER
SET search_path = ''
AS $$
  SELECT * FROM private.get_my_pending_admin_handover_internal()
$$;

CREATE OR REPLACE FUNCTION public.accept_admin_handover(p_request_id uuid)
RETURNS uuid
LANGUAGE sql
SECURITY INVOKER
SET search_path = ''
AS $$
  SELECT private.accept_admin_handover_internal(p_request_id)
$$;

REVOKE ALL ON FUNCTION public.get_my_pending_admin_handover() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.accept_admin_handover(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_my_pending_admin_handover() TO authenticated;
GRANT EXECUTE ON FUNCTION public.accept_admin_handover(uuid) TO authenticated;
