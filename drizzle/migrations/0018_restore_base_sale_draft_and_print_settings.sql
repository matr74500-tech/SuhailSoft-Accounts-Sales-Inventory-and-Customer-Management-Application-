CREATE OR REPLACE FUNCTION public.save_sale_draft(
  _id uuid, _customer_id uuid, _customer_name text, _warehouse uuid,
  _currency_code text, _rate_to_yer numeric, _payment_method text,
  _affects_drawer boolean, _paid_amount numeric, _discount_yer numeric,
  _tax_yer numeric, _notes text, _items jsonb
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE invoice_id uuid; item jsonb; subtotal numeric := 0; invoice_status text;
  current_rate numeric; quantity numeric; price numeric; product_id uuid; tier text;
  line_wh uuid; line_unit text; line_bonus numeric; line_disc numeric; line_tax numeric; line_note text;
  line_base numeric; line_total numeric;
BEGIN
  IF NOT public.employee_can(auth.uid(), 'pages', 'sales') OR NOT public.employee_can(auth.uid(), 'actions', 'sales.draft') THEN RAISE EXCEPTION 'غير مصرح بحفظ فواتير البيع'; END IF;
  IF _warehouse IS NULL OR _rate_to_yer IS NULL OR _rate_to_yer <= 0 OR _paid_amount IS NULL OR _paid_amount < 0 OR coalesce(_discount_yer,0) < 0 OR coalesce(_tax_yer,0) < 0 OR jsonb_typeof(_items) <> 'array' OR jsonb_array_length(_items)=0 THEN RAISE EXCEPTION 'بيانات الفاتورة غير صالحة'; END IF;
  SELECT rate_to_yer INTO current_rate FROM public.exchange_rates WHERE currency_code=_currency_code ORDER BY effective_at DESC, created_at DESC LIMIT 1;
  IF current_rate IS NULL OR current_rate <> _rate_to_yer THEN RAISE EXCEPTION 'تغير سعر الصرف؛ حدّث الفاتورة بالسعر الحالي'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.warehouses WHERE id=_warehouse) THEN RAISE EXCEPTION 'المستودع غير موجود'; END IF;
  IF _customer_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.customers WHERE id=_customer_id AND active) THEN RAISE EXCEPTION 'العميل غير موجود أو غير نشط'; END IF;
  IF _id IS NULL THEN
    INSERT INTO public.sales_invoices (customer_id, customer_name, warehouse_id, currency_code, exchange_rate_to_yer, payment_method, affects_drawer, paid_amount, discount_yer, tax_yer, notes, created_by)
    VALUES (_customer_id, nullif(btrim(_customer_name),''), _warehouse, _currency_code, _rate_to_yer, coalesce(_payment_method,'نقدي'), coalesce(_affects_drawer,true), _paid_amount, coalesce(_discount_yer,0), coalesce(_tax_yer,0), _notes, auth.uid()) RETURNING id INTO invoice_id;
  ELSE
    SELECT status INTO invoice_status FROM public.sales_invoices WHERE id=_id AND created_by=auth.uid() FOR UPDATE;
    IF invoice_status IS DISTINCT FROM 'draft' THEN RAISE EXCEPTION 'لا يمكن تعديل فاتورة غير مسودة'; END IF;
    invoice_id := _id;
    UPDATE public.sales_invoices SET customer_id=_customer_id, customer_name=nullif(btrim(_customer_name),''), warehouse_id=_warehouse, currency_code=_currency_code, exchange_rate_to_yer=_rate_to_yer, payment_method=coalesce(_payment_method,'نقدي'), affects_drawer=coalesce(_affects_drawer,true), paid_amount=_paid_amount, discount_yer=coalesce(_discount_yer,0), tax_yer=coalesce(_tax_yer,0), notes=_notes WHERE id=invoice_id;
    DELETE FROM public.sales_items WHERE sales_items.invoice_id=invoice_id;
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
    IF NOT EXISTS (SELECT 1 FROM public.products WHERE id=product_id) THEN RAISE EXCEPTION 'الصنف غير موجود'; END IF;
    IF NOT EXISTS (SELECT 1 FROM public.warehouses WHERE id=line_wh) THEN RAISE EXCEPTION 'مستودع الصنف غير موجود'; END IF;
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
  UPDATE public.sales_invoices SET subtotal_yer=subtotal, total_yer=greatest(0, subtotal-coalesce(discount_yer,0)+coalesce(tax_yer,0)) WHERE id=invoice_id;
  RETURN invoice_id;
END $$;
REVOKE ALL ON FUNCTION public.save_sale_draft(uuid,uuid,text,uuid,text,numeric,text,boolean,numeric,numeric,numeric,text,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_sale_draft(uuid,uuid,text,uuid,text,numeric,text,boolean,numeric,numeric,numeric,text,jsonb) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.save_print_settings(
  _document_type text, _paper_size text, _orientation text,
  _margin_top numeric, _margin_bottom numeric, _margin_left numeric, _margin_right numeric,
  _font_family text, _font_size numeric, _primary_color text, _secondary_color text, _accent_color text,
  _show_logo boolean, _show_shop_name boolean, _show_shop_address boolean, _show_shop_phone boolean,
  _show_customer_info boolean, _show_items_table boolean, _show_totals boolean, _show_tax boolean,
  _show_discount boolean, _show_payment_method boolean, _show_date_time boolean, _show_qr_code boolean,
  _show_barcode boolean, _show_footer boolean, _footer_text text, _printer_type text, _copies numeric
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','settings') OR NOT public.employee_can(auth.uid(),'actions','settings.manage') THEN RAISE EXCEPTION 'غير مصرح بتعديل إعدادات الطباعة'; END IF;
  IF _document_type NOT IN ('invoice','receipt','voucher','label','report') THEN RAISE EXCEPTION 'نوع وثيقة غير صالح'; END IF;
  IF _paper_size NOT IN ('a4','a5','receipt_80','receipt_58','pos_58','custom') THEN RAISE EXCEPTION 'حجم الورق غير صالح'; END IF;
  IF _orientation NOT IN ('portrait','landscape') THEN RAISE EXCEPTION 'اتجاه الورق غير صالح'; END IF;
  IF _font_size IS NULL OR _font_size <= 0 OR _font_size > 72 THEN RAISE EXCEPTION 'حجم الخط غير صالح'; END IF;
  IF _printer_type IS NOT NULL AND _printer_type NOT IN ('thermal','a4','a5','pos','network','none') THEN RAISE EXCEPTION 'نوع الطابعة غير صالح'; END IF;
  IF _copies IS NULL OR _copies < 1 OR _copies > 10 THEN RAISE EXCEPTION 'عدد النسخ غير صالح'; END IF;
  INSERT INTO public.print_settings (
    document_type, paper_size, orientation, margin_top, margin_bottom, margin_left, margin_right,
    font_family, font_size, primary_color, secondary_color, accent_color, show_logo, show_shop_name,
    show_shop_address, show_shop_phone, show_customer_info, show_items_table, show_totals, show_tax,
    show_discount, show_payment_method, show_date_time, show_qr_code, show_barcode, show_footer,
    footer_text, printer_type, copies, updated_at
  ) VALUES (
    _document_type, _paper_size, _orientation, _margin_top, _margin_bottom, _margin_left, _margin_right,
    _font_family, _font_size, _primary_color, _secondary_color, _accent_color, _show_logo, _show_shop_name,
    _show_shop_address, _show_shop_phone, _show_customer_info, _show_items_table, _show_totals, _show_tax,
    _show_discount, _show_payment_method, _show_date_time, _show_qr_code, _show_barcode, _show_footer,
    _footer_text, _printer_type, _copies, now()
  )
  ON CONFLICT (document_type) DO UPDATE SET
    paper_size=excluded.paper_size, orientation=excluded.orientation, margin_top=excluded.margin_top,
    margin_bottom=excluded.margin_bottom, margin_left=excluded.margin_left, margin_right=excluded.margin_right,
    font_family=excluded.font_family, font_size=excluded.font_size, primary_color=excluded.primary_color,
    secondary_color=excluded.secondary_color, accent_color=excluded.accent_color, show_logo=excluded.show_logo,
    show_shop_name=excluded.show_shop_name, show_shop_address=excluded.show_shop_address,
    show_shop_phone=excluded.show_shop_phone, show_customer_info=excluded.show_customer_info,
    show_items_table=excluded.show_items_table, show_totals=excluded.show_totals, show_tax=excluded.show_tax,
    show_discount=excluded.show_discount, show_payment_method=excluded.show_payment_method,
    show_date_time=excluded.show_date_time, show_qr_code=excluded.show_qr_code,
    show_barcode=excluded.show_barcode, show_footer=excluded.show_footer, footer_text=excluded.footer_text,
    printer_type=excluded.printer_type, copies=excluded.copies, updated_at=now();
END $$;
REVOKE ALL ON FUNCTION public.save_print_settings(text,text,text,numeric,numeric,numeric,numeric,text,numeric,text,text,text,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,text,text,numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_print_settings(text,text,text,numeric,numeric,numeric,numeric,text,numeric,text,text,text,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,text,text,numeric) TO authenticated, service_role;
NOTIFY pgrst, 'reload schema';