CREATE OR REPLACE FUNCTION public.save_sale_draft_base(
  _id uuid, _customer_id uuid, _customer_name text, _warehouse uuid,
  _currency_code text, _rate_to_yer numeric, _payment_method text,
  _affects_drawer boolean, _paid_amount numeric, _discount_yer numeric,
  _tax_yer numeric, _notes text, _items jsonb
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
#variable_conflict use_variable
DECLARE invoice_id uuid; item jsonb; subtotal numeric := 0; invoice_status text;
  invoice_owner uuid; invoice_found boolean := false;
  current_rate numeric; quantity numeric; price numeric; product_id uuid; tier text;
  line_wh uuid; line_unit text; line_bonus numeric; line_disc numeric; line_tax numeric; line_note text;
  line_base numeric; line_total numeric;
BEGIN
  IF NOT public.employee_can(auth.uid(), 'pages', 'sales') OR NOT public.employee_can(auth.uid(), 'actions', 'sales.draft') THEN RAISE EXCEPTION 'غير مصرح بحفظ فواتير البيع'; END IF;
  IF _warehouse IS NULL OR _rate_to_yer IS NULL OR _rate_to_yer <= 0 OR _paid_amount IS NULL OR _paid_amount < 0 OR coalesce(_discount_yer,0) < 0 OR coalesce(_tax_yer,0) < 0 OR jsonb_typeof(_items) <> 'array' OR jsonb_array_length(_items)=0 THEN RAISE EXCEPTION 'بيانات الفاتورة غير صالحة'; END IF;
  SELECT er.rate_to_yer INTO current_rate FROM public.exchange_rates er WHERE er.currency_code=_currency_code ORDER BY er.effective_at DESC, er.created_at DESC LIMIT 1;
  IF current_rate IS NULL OR current_rate <> _rate_to_yer THEN RAISE EXCEPTION 'تغير سعر الصرف؛ حدّث الفاتورة بالسعر الحالي'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.warehouses w WHERE w.id=_warehouse) THEN RAISE EXCEPTION 'المستودع غير موجود'; END IF;
  IF _customer_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.customers c WHERE c.id=_customer_id AND c.active) THEN RAISE EXCEPTION 'العميل غير موجود أو غير نشط'; END IF;
  IF _id IS NOT NULL THEN
    SELECT si.status, si.created_by INTO invoice_status, invoice_owner FROM public.sales_invoices si WHERE si.id=_id FOR UPDATE;
    invoice_found := FOUND;
  END IF;
  IF _id IS NULL OR NOT invoice_found THEN
    INSERT INTO public.sales_invoices (id, customer_id, customer_name, warehouse_id, currency_code, exchange_rate_to_yer, payment_method, affects_drawer, paid_amount, discount_yer, tax_yer, notes, created_by)
    VALUES (coalesce(_id, gen_random_uuid()), _customer_id, nullif(btrim(_customer_name),''), _warehouse, _currency_code, _rate_to_yer, coalesce(_payment_method,'نقدي'), coalesce(_affects_drawer,true), _paid_amount, coalesce(_discount_yer,0), coalesce(_tax_yer,0), _notes, auth.uid()) RETURNING id INTO invoice_id;
  ELSE
    IF invoice_owner IS DISTINCT FROM auth.uid() OR invoice_status IS DISTINCT FROM 'draft' THEN RAISE EXCEPTION 'لا يمكن تعديل فاتورة غير مسودة'; END IF;
    invoice_id := _id;
    UPDATE public.sales_invoices si SET customer_id=_customer_id, customer_name=nullif(btrim(_customer_name),''), warehouse_id=_warehouse, currency_code=_currency_code, exchange_rate_to_yer=_rate_to_yer, payment_method=coalesce(_payment_method,'نقدي'), affects_drawer=coalesce(_affects_drawer,true), paid_amount=_paid_amount, discount_yer=coalesce(_discount_yer,0), tax_yer=coalesce(_tax_yer,0), notes=_notes WHERE si.id=_id;
    DELETE FROM public.sales_items it WHERE it.invoice_id=_id;
  END IF;
  FOR item IN SELECT value FROM jsonb_array_elements(_items) LOOP
    product_id := (item->>'product_id')::uuid;
    quantity := (item->>'quantity')::numeric;
    price := (item->>'unit_price_yer')::numeric;
    tier := coalesce(nullif(trim(item->>'price_tier'),''),'price');
    line_wh := nullif(item->>'warehouse_id','')::uuid;
    line_unit := nullif(trim(item->>'unit_name'),'');
    line_bonus := coalesce(nullif(item->>'bonus_qty','')::numeric, 0);
    line_disc := coalesce(nullif(item->>'line_discount_yer','')::numeric, 0);
    line_tax := coalesce(nullif(item->>'line_tax_yer','')::numeric, 0);
    line_note := nullif(trim(item->>'note'),'');
    IF line_wh IS NULL THEN line_wh := _warehouse; END IF;
    IF quantity IS NULL OR quantity <= 0 OR price IS NULL OR price < 0 OR line_bonus < 0 OR line_disc < 0 OR line_tax < 0 OR tier NOT IN ('price','price_special','price_half','price_wholesale','price_bulk') THEN RAISE EXCEPTION 'بيانات صنف غير صالحة'; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.products p WHERE p.id=product_id) THEN RAISE EXCEPTION 'الصنف غير موجود'; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.warehouses w WHERE w.id=line_wh) THEN RAISE EXCEPTION 'مستودع الصنف غير موجود'; END IF;
    IF NOT public.employee_can(auth.uid(), 'actions', 'sales.override_price') AND NOT EXISTS (
      SELECT 1 FROM public.products p WHERE p.id=product_id AND CASE tier WHEN 'price' THEN p.price WHEN 'price_special' THEN p.price_special WHEN 'price_half' THEN p.price_half WHEN 'price_wholesale' THEN p.price_wholesale ELSE p.price_bulk END = price
    ) THEN RAISE EXCEPTION 'لا تملك صلاحية تعديل سعر الصنف'; END IF;
    line_base := quantity * price;
    line_total := greatest(0, line_base - line_disc + line_tax);
    INSERT INTO public.sales_items (invoice_id, product_id, quantity, unit_price_yer, price_tier, total_yer, warehouse_id, unit_name, bonus_qty, line_discount_yer, line_tax_yer, note)
    VALUES (invoice_id, product_id, quantity, price, tier, line_total, line_wh, line_unit, line_bonus, line_disc, line_tax, line_note);
    subtotal := subtotal + line_total;
  END LOOP;
  IF _paid_amount * _rate_to_yer > greatest(0, subtotal-coalesce(_discount_yer,0)+coalesce(_tax_yer,0)) THEN RAISE EXCEPTION 'المبلغ المدفوع أكبر من إجمالي الفاتورة'; END IF;
  UPDATE public.sales_invoices si SET subtotal_yer=subtotal, total_yer=greatest(0, subtotal-coalesce(si.discount_yer,0)+coalesce(si.tax_yer,0)) WHERE si.id=invoice_id;
  RETURN invoice_id;
END $$;
REVOKE ALL ON FUNCTION public.save_sale_draft_base(uuid,uuid,text,uuid,text,numeric,text,boolean,numeric,numeric,numeric,text,jsonb) FROM PUBLIC, anon, authenticated;