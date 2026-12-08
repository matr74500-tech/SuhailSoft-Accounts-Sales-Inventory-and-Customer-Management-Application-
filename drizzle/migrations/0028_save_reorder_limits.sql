CREATE OR REPLACE FUNCTION public.save_reorder_limits(_items jsonb)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE item jsonb; pid uuid; lvl numeric; q numeric; changed integer := 0;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'غير مصرح'; END IF;
  IF NOT public.employee_can(auth.uid(),'pages','reorders') THEN
    RAISE EXCEPTION 'غير مصرح بإدارة حدود إعادة الطلب';
  END IF;
  IF NOT public.employee_can(auth.uid(),'actions','inventory.edit') THEN
    RAISE EXCEPTION 'لا تملك صلاحية تعديل الصنف';
  END IF;
  IF NOT public.employee_can(auth.uid(),'fields','reorder_level')
     OR NOT public.employee_can(auth.uid(),'fields','reorder_qty') THEN
    RAISE EXCEPTION 'لا تملك صلاحية حقول حد الطلب وكمية إعادة التوريد';
  END IF;
  IF _items IS NULL OR jsonb_typeof(_items) <> 'array' THEN
    RAISE EXCEPTION 'بيانات غير صالحة';
  END IF;
  IF jsonb_array_length(_items) > 2000 THEN
    RAISE EXCEPTION 'عدد الأصناف كبير جدًا، احفظ على دفعات';
  END IF;
  FOR item IN SELECT * FROM jsonb_array_elements(_items) LOOP
    pid := (item->>'product_id')::uuid;
    lvl := (item->>'reorder_level')::numeric;
    q := (item->>'reorder_qty')::numeric;
    IF pid IS NULL OR lvl IS NULL OR q IS NULL THEN RAISE EXCEPTION 'بيانات غير صالحة'; END IF;
    IF lvl < 0 OR q < 0 THEN RAISE EXCEPTION 'لا يمكن أن يكون الحد أو الكمية أقل من صفر'; END IF;
    UPDATE public.products
      SET reorder_level = lvl, reorder_qty = q, updated_at = now()
      WHERE id = pid AND (reorder_level IS DISTINCT FROM lvl OR reorder_qty IS DISTINCT FROM q);
    IF FOUND THEN changed := changed + 1; END IF;
  END LOOP;
  RETURN changed;
END $function$;

REVOKE EXECUTE ON FUNCTION public.save_reorder_limits(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_reorder_limits(jsonb) TO authenticated, service_role;