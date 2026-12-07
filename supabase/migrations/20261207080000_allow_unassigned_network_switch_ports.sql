-- Allow a switch port to be registered before its physical number is known.
-- Multiple NULL port numbers are permitted by the existing UNIQUE(switch_id, port_number)
-- constraint, while assigned numbers remain unique per switch.
ALTER TABLE public.network_switch_ports
  ALTER COLUMN port_number DROP NOT NULL;

ALTER TABLE public.network_switch_ports
  DROP CONSTRAINT IF EXISTS network_switch_ports_port_number_check;

ALTER TABLE public.network_switch_ports
  ADD CONSTRAINT network_switch_ports_port_number_check
  CHECK (port_number IS NULL OR port_number > 0);

CREATE OR REPLACE FUNCTION public.save_network_switch_with_ports(
  p_switch jsonb,
  p_ports jsonb
) RETURNS void
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $$
DECLARE
  v_id text;
  v_ports_count integer;
BEGIN
  IF auth.uid() IS NULL OR NOT public.is_app_admin() THEN
    RAISE EXCEPTION 'صلاحية مدير النظام مطلوبة';
  END IF;

  IF jsonb_typeof(p_switch) <> 'object' OR jsonb_typeof(p_ports) <> 'array' THEN
    RAISE EXCEPTION 'بيانات السويتش أو المنافذ غير صالحة';
  END IF;

  v_id := NULLIF(p_switch->>'id', '');
  IF v_id IS NULL THEN
    RAISE EXCEPTION 'معرّف السويتش مطلوب';
  END IF;

  IF COALESCE(p_switch->>'ports_count', '') !~ '^[1-9][0-9]*$' THEN
    RAISE EXCEPTION 'عدد منافذ السويتش غير صالح';
  END IF;
  v_ports_count := (p_switch->>'ports_count')::integer;

  IF jsonb_array_length(p_ports) > v_ports_count THEN
    RAISE EXCEPTION 'عدد المنافذ المسجلة يتجاوز السعة الفيزيائية للسويتش';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM jsonb_to_recordset(p_ports) AS p(port_number integer, device_id text)
    WHERE p.port_number IS NOT NULL
      AND (p.port_number < 1 OR p.port_number > v_ports_count)
  ) THEN
    RAISE EXCEPTION 'رقم منفذ خارج نطاق السويتش';
  END IF;

  IF EXISTS (
    SELECT p.port_number
    FROM jsonb_to_recordset(p_ports) AS p(port_number integer)
    WHERE p.port_number IS NOT NULL
    GROUP BY p.port_number
    HAVING COUNT(*) > 1
  ) THEN
    RAISE EXCEPTION 'أرقام المنافذ مكررة';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM jsonb_to_recordset(p_ports) AS p(device_id text)
    WHERE p.device_id IS NOT NULL
      AND NOT EXISTS (SELECT 1 FROM public.devices d WHERE d.id = p.device_id)
  ) THEN
    RAISE EXCEPTION 'يوجد جهاز غير مسجل في سجل الأصول';
  END IF;

  IF EXISTS (
    SELECT p.device_id
    FROM jsonb_to_recordset(p_ports) AS p(device_id text)
    WHERE p.device_id IS NOT NULL
    GROUP BY p.device_id
    HAVING COUNT(*) > 1
  ) THEN
    RAISE EXCEPTION 'لا يمكن ربط الجهاز نفسه بأكثر من منفذ';
  END IF;

  INSERT INTO public.network_switches
    (id, switch_number, name, model, location, ports_count, status, notes, data)
  VALUES (
    v_id,
    p_switch->>'switch_number',
    p_switch->>'name',
    p_switch->>'model',
    p_switch->>'location',
    p_switch->>'ports_count',
    p_switch->>'status',
    p_switch->>'notes',
    COALESCE(p_switch->'data', '{}'::jsonb)
  )
  ON CONFLICT (id) DO UPDATE SET
    switch_number = EXCLUDED.switch_number,
    name = EXCLUDED.name,
    model = EXCLUDED.model,
    location = EXCLUDED.location,
    ports_count = EXCLUDED.ports_count,
    status = EXCLUDED.status,
    notes = EXCLUDED.notes,
    data = EXCLUDED.data;

  DELETE FROM public.network_switch_ports WHERE switch_id = v_id;

  INSERT INTO public.network_switch_ports
    (id, switch_id, port_number, point_number, office_location,
     device_id, connected_device_label, notes)
  SELECT
    COALESCE(
      NULLIF(p.id, ''),
      'swp_' || md5(v_id || ':' || COALESCE(p.port_number::text, gen_random_uuid()::text))
    ),
    v_id,
    p.port_number,
    p.point_number,
    p.office_location,
    p.device_id,
    p.connected_device_label,
    p.notes
  FROM jsonb_to_recordset(p_ports) AS p(
    id text,
    port_number integer,
    point_number text,
    office_location text,
    device_id text,
    connected_device_label text,
    notes text
  );
END;
$$;

REVOKE ALL ON FUNCTION public.save_network_switch_with_ports(jsonb, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_network_switch_with_ports(jsonb, jsonb) TO authenticated;
