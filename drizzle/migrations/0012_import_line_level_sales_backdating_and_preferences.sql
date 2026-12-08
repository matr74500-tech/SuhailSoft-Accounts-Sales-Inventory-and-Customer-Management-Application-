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
    INSERT INTO public.sales_invoices (customer_id, customer_name, warehouse_id, currency_code, exchange_rate_to_yer, payment_method, affects_drawer, paid_amount, discount_yer, tax_yer        , notes, created_by)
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
    line_disc := coalesce(nullif(item->>'line_discount_yer','')::numeric, 已然0);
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
GRANT EXECUTE ON FUNCTION public.save_sale_draft(uuid,uuid,text,uuid,text,numeric,text,boolean,numeric,numeric,numeric,text,jsonb) TO authenticated;

DO $$ DECLARE def text; BEGIN
  def:=pg_get_functiondef('public.save_sale_draft(uuid,uuid,text,uuid,text,numeric,text,boolean,numeric,numeric,numeric,text,jsonb)'::regprocedure);
  def:=replace(def,'已然0','0'); EXECUTE def;
  def:=pg_get_functiondef('public.set_product_free_price(uuid,uuid,numeric)'::regprocedure);
  def:=replace(def,'从来没有1','1'); EXECUTE def;
END $$;
CREATE OR REPLACE FUNCTION public.post_sale(_id uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE inv public.sales_invoices; line record; available numeric; due_yer numeric;
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','sales') OR NOT public.employee_can(auth.uid(),'actions','sales.post') OR NOT public.employee_can(auth.uid(),'fields','quantity') THEN RAISE EXCEPTION 'غير مصرح بترحيل فاتورة البيع'; END IF;
  SELECT * INTO inv FROM public.sales_invoices WHERE id=_id FOR UPDATE;
  IF inv.id IS NULL THEN RAISE EXCEPTION 'الفاتورة غير موجودة'; END IF;
  IF inv.status='posted' THEN RETURN; END IF;
  IF inv.status<>'draft' THEN RAISE EXCEPTION 'الفاتورة ليست مسودة'; END IF;
  IF NOT EXISTS(SELECT 1 FROM public.sales_items WHERE invoice_id=inv.id) THEN RAISE EXCEPTION 'الفاتورة فارغة'; END IF;
  IF inv.affects_drawer AND EXISTS(SELECT 1 FROM public.daily_cash_closings WHERE business_date=inv.document_date AND currency_code=inv.currency_code) THEN RAISE EXCEPTION 'تم إقفال الصندوق لهذه العملة في تاريخ الفاتورة'; END IF;
  FOR line IN SELECT product_id,coalesce(warehouse_id,inv.warehouse_id) AS wh_id,sum(quantity+coalesce(bonus_qty,0)) AS total_qty FROM public.sales_items WHERE invoice_id=inv.id GROUP BY product_id,coalesce(warehouse_id,inv.warehouse_id) ORDER BY product_id LOOP
    SELECT quantity INTO available FROM public.stock WHERE product_id=line.product_id AND warehouse_id=line.wh_id FOR UPDATE;
    IF coalesce(available,0)<line.total_qty THEN RAISE EXCEPTION 'الرصيد غير كافٍ للصنف %',line.product_id; END IF;
    UPDATE public.stock SET quantity=quantity-line.total_qty,updated_at=now() WHERE product_id=line.product_id AND warehouse_id=line.wh_id;
    INSERT INTO public.stock_movements(product_id,warehouse_id,kind,quantity,user_id,note,operation_id) VALUES(line.product_id,line.wh_id,'sale',-line.total_qty,auth.uid(),'فاتورة بيع '||coalesce(inv.number,inv.id::text),inv.operation_id);
  END LOOP;
  due_yer:=greatest(0,inv.total_yer-inv.paid_amount*inv.exchange_rate_to_yer);
  IF inv.customer_id IS NOT NULL THEN UPDATE public.customers SET balance_yer=balance_yer+due_yer,last_sale_at=now(),updated_at=now() WHERE id=inv.customer_id; END IF;
  IF inv.paid_amount>0 AND inv.affects_drawer THEN INSERT INTO public.cash_transactions(source_type,source_id,currency_code,amount,rate_to_yer,payment_method,affects_drawer,created_by) VALUES('sale',inv.id,inv.currency_code,inv.paid_amount,inv.exchange_rate_to_yer,inv.payment_method,true,auth.uid()); END IF;
  UPDATE public.sales_invoices SET status='posted',posted_at=now(),updated_at=now() WHERE id=inv.id;
END $$;
REVOKE ALL ON FUNCTION public.post_sale(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.post_sale(uuid) TO authenticated;
CREATE OR REPLACE FUNCTION public.save_sale_draft(
 _id uuid,_customer_id uuid,_customer_name text,_warehouse uuid,_currency_code text,_rate_to_yer numeric,_payment_method text,
 _affects_drawer boolean,_paid_amount numeric,_discount_yer numeric,_tax_yer numeric,_notes text,_items jsonb,
 _document_date date DEFAULT NULL,_is_backdated boolean DEFAULT false,_backdate_reason text DEFAULT NULL,_manual_number text DEFAULT NULL
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE invoice_id uuid; doc_date date; dn text;
BEGIN
  doc_date:=coalesce(_document_date,current_date);
  IF doc_date>current_date THEN RAISE EXCEPTION 'لا يمكن تحديد تاريخ مستقبلي للفاتورة'; END IF;
  IF _manual_number IS NOT NULL AND btrim(_manual_number)<>'' THEN dn:=public.next_document_number('sales_invoice',doc_date,_manual_number); END IF;
  invoice_id:=public.save_sale_draft(_id,_customer_id,_customer_name,_warehouse,_currency_code,_rate_to_yer,_payment_method,_affects_drawer,_paid_amount,_discount_yer,_tax_yer,_notes,_items);
  UPDATE public.sales_invoices SET document_date=doc_date,is_backdated=coalesce(_is_backdated,false) OR doc_date<>current_date,backdate_reason=nullif(btrim(_backdate_reason),''),display_number=coalesce(dn,display_number) WHERE id=invoice_id;
  RETURN invoice_id;
END $$;
REVOKE ALL ON FUNCTION public.save_sale_draft(uuid,uuid,text,uuid,text,numeric,text,boolean,numeric,numeric,numeric,text,jsonb,date,boolean,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_sale_draft(uuid,uuid,text,uuid,text,numeric,text,boolean,numeric,numeric,numeric,text,jsonb,date,boolean,text,text) TO authenticated;
CREATE OR REPLACE FUNCTION public.save_sale_draft_offline(
 _id uuid,_customer_id uuid,_customer_name text,_warehouse uuid,_currency_code text,_rate_to_yer numeric,_payment_method text,
 _affects_drawer boolean,_paid_amount numeric,_discount_yer numeric,_tax_yer numeric,_notes text,_items jsonb,
 _document_date date DEFAULT NULL,_is_backdated boolean DEFAULT false,_backdate_reason text DEFAULT NULL,_manual_number text DEFAULT NULL
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN RETURN public.save_sale_draft(_id,_customer_id,_customer_name,_warehouse,_currency_code,_rate_to_yer,_payment_method,_affects_drawer,_paid_amount,_discount_yer,_tax_yer,_notes,_items,_document_date,_is_backdated,_backdate_reason,_manual_number); END $$;
REVOKE ALL ON FUNCTION public.save_sale_draft_offline(uuid,uuid,text,uuid,text,numeric,text,boolean,numeric,numeric,numeric,text,jsonb,date,boolean,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_sale_draft_offline(uuid,uuid,text,uuid,text,numeric,text,boolean,numeric,numeric,numeric,text,jsonb,date,boolean,text,text) TO authenticated;
CREATE OR REPLACE FUNCTION public.post_sale_offline(_id uuid,_operation_id uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE inv public.sales_invoices;
BEGIN
  SELECT * INTO inv FROM public.sales_invoices WHERE id=_id FOR UPDATE;
  IF inv.id IS NULL THEN RAISE EXCEPTION 'الفاتورة غير موجودة'; END IF;
  IF inv.status='posted' THEN RETURN; END IF;
  IF EXISTS(SELECT 1 FROM public.offline_operation_receipts WHERE operation_id=_operation_id) THEN RETURN; END IF;
  INSERT INTO public.offline_operation_receipts(operation_id,operation_kind,user_id) VALUES(_operation_id,'post_sale_offline',auth.uid()) ON CONFLICT(operation_id) DO NOTHING;
  UPDATE public.sales_invoices SET operation_id=_operation_id WHERE id=_id;
  PERFORM public.post_sale(_id);
END $$;
REVOKE ALL ON FUNCTION public.post_sale_offline(uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.post_sale_offline(uuid,uuid) TO authenticated;
INSERT INTO public.offline_rpc_allowlist(rpc_name,allowed) VALUES
('save_payment_plan',true),('save_sale_draft_offline',true),('save_purchase_order_draft_offline',true),('post_sale_offline',true),('post_return_offline',true),('post_purchase_offline',true),('set_stock_offline',true),('set_stock_batch_offline',true),('transfer_shelf_stock_offline',true),('close_daily_cash_offline',true),('save_voucher_draft_offline',true),('post_voucher_offline',true),('save_customer_offline',true),('save_supplier_offline',true),('save_product_supplier_offline',true),('save_product_offline',true),('save_product_units_offline',true),('save_product_opening_balances_offline',true),('save_product_suppliers_offline',true),('save_catalog_setting_offline',true),('upload_product_image_offline',true),('record_general_expense_offline',true)
ON CONFLICT(rpc_name) DO UPDATE SET allowed=excluded.allowed;

ALTER TABLE public.app_settings
ADD COLUMN IF NOT EXISTS business_name text,
ADD COLUMN IF NOT EXISTS business_activity text,
ADD COLUMN IF NOT EXISTS address text,
ADD COLUMN IF NOT EXISTS contact_numbers text,
ADD COLUMN IF NOT EXISTS logo_url text,
ADD COLUMN IF NOT EXISTS marketing_slogans jsonb NOT NULL DEFAULT '[]'::jsonb,
ADD COLUMN IF NOT EXISTS active_marketing_slogan_index integer NOT NULL DEFAULT 0;
INSERT INTO public.app_settings(id) VALUES(1) ON CONFLICT(id) DO NOTHING;
ALTER TABLE public.print_settings
ADD COLUMN IF NOT EXISTS show_cashier_name boolean NOT NULL DEFAULT true,
ADD COLUMN IF NOT EXISTS show_customer_balance boolean NOT NULL DEFAULT false,
ADD COLUMN IF NOT EXISTS show_tasqit boolean NOT NULL DEFAULT false,
ADD COLUMN IF NOT EXISTS marketing_mode text NOT NULL DEFAULT 'footer' CHECK(marketing_mode IN('footer','header','none'));
ALTER TABLE public.ui_theme_settings
ADD COLUMN IF NOT EXISTS start_screen_path text NOT NULL DEFAULT '/',
ADD COLUMN IF NOT EXISTS visible_columns jsonb NOT NULL DEFAULT '{}'::jsonb,
ADD COLUMN IF NOT EXISTS max_discount_percent numeric NOT NULL DEFAULT 100 CHECK(max_discount_percent>=0 AND max_discount_percent<=100),
ADD COLUMN IF NOT EXISTS feature_flags jsonb NOT NULL DEFAULT '{}'::jsonb;
CREATE OR REPLACE FUNCTION public.copy_user_ui_settings(_from_user uuid,_to_user uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE src public.ui_theme_settings;
BEGIN
  IF NOT public.has_role(auth.uid(),'admin') THEN RAISE EXCEPTION 'غير مصرح بنسخ الإعدادات بين المستخدمين'; END IF;
  IF _from_user IS NULL OR _to_user IS NULL OR _from_user=_to_user THEN RAISE EXCEPTION 'بيانات نسخ الإعدادات غير صالحة'; END IF;
  SELECT * INTO src FROM public.ui_theme_settings WHERE user_id=_from_user;
  IF src.id IS NULL THEN RAISE EXCEPTION 'لا توجد إعدادات مصدر لهذا المستخدم'; END IF;
  INSERT INTO public.ui_theme_settings(user_id,theme_mode,primary_color,secondary_color,accent_color,font_family,font_size,language,rtl_layout,compact_mode,show_avatars,show_animations,notification_enabled,notification_importance,notification_sound,notification_vibrate,start_screen_path,visible_columns,max_discount_percent,feature_flags)
  VALUES(_to_user,src.theme_mode,src.primary_color,src.secondary_color,src.accent_color,src.font_family,src.font_size,src.language,src.rtl_layout,src.compact_mode,src.show_avatars,src.show_animations,src.notification_enabled,src.notification_importance,src.notification_sound,src.notification_vibrate,src.start_screen_path,src.visible_columns,src.max_discount_percent,src.feature_flags)
  ON CONFLICT(user_id) DO UPDATE SET theme_mode=excluded.theme_mode,primary_color=excluded.primary_color,secondary_color=excluded.secondary_color,accent_color=excluded.accent_color,font_family=excluded.font_family,font_size=excluded.font_size,language=excluded.language,rtl_layout=src.rtl_layout,compact_mode=excluded.compact_mode,show_avatars=excluded.show_avatars,show_animations=excluded.show_animations,notification_enabled=excluded.notification_enabled,notification_importance=excluded.notification_importance,notification_sound=excluded.notification_sound,notification_vibrate=excluded.notification_vibrate,start_screen_path=excluded.start_screen_path,visible_columns=excluded.visible_columns,max_discount_percent=excluded.max_discount_percent,feature_flags=excluded.feature_flags,updated_at=now();
  PERFORM public.log_system_activity('ui_settings.copied','user',_to_user,jsonb_build_object('from_user',_from_user));
END $$;
REVOKE ALL ON FUNCTION public.copy_user_ui_settings(uuid,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.copy_user_ui_settings(uuid,uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.save_print_settings(
 _document_type text,_paper_size text,_orientation text,_margin_top numeric,_margin_bottom numeric,_margin_left numeric,_margin_right numeric,
 _font_family text,_font_size numeric,_primary_color text,_secondary_color text,_accent_color text,
 _show_logo boolean,_show_shop_name boolean,_show_shop_address boolean,_show_shop_phone boolean,_show_customer_info boolean,_show_items_table boolean,
 _show_totals boolean,_show_tax boolean,_show_discount boolean,_show_payment_method boolean,_show_date_time boolean,_show_qr_code boolean,_show_barcode boolean,_show_footer boolean,
 _footer_text text,_printer_type text,_copies numeric,_show_cashier_name boolean DEFAULT true,_show_customer_balance boolean DEFAULT false,_show_tasqit boolean DEFAULT false,_marketing_mode text DEFAULT 'footer'
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF _marketing_mode NOT IN('footer','header','none') THEN RAISE EXCEPTION 'وضع التسويق غير صالح'; END IF;
  PERFORM public.save_print_settings(_document_type,_paper_size,_orientation,_margin_top,_margin_bottom,_margin_left,_margin_right,_font_family,_font_size,_primary_color,_secondary_color,_accent_color,_show_logo,_show_shop_name,_show_shop_address,_show_shop_phone,_show_customer_info,_show_items_table,_show_totals,_show_tax,_show_discount,_show_payment_method,_show_date_time,_show_qr_code,_show_barcode,_show_footer,_footer_text,_printer_type,_copies);
  UPDATE public.print_settings SET show_cashier_name=coalesce(_show_cashier_name,true),show_customer_balance=coalesce(_show_customer_balance,false),show_tasqit=coalesce(_show_tasqit,false),marketing_mode=coalesce(_marketing_mode,'footer'),updated_at=now() WHERE document_type=_document_type;
END $$;
REVOKE ALL ON FUNCTION public.save_print_settings(text,text,text,numeric,numeric,numeric,numeric,text,numeric,text,text,text,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,text,text,numeric,boolean,boolean,boolean,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_print_settings(text,text,text,numeric,numeric,numeric,numeric,text,numeric,text,text,text,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,text,text,numeric,boolean,boolean,boolean,text) TO authenticated;
CREATE OR REPLACE FUNCTION public.save_ui_theme_settings(
 _theme_mode text,_primary_color text,_secondary_color text,_accent_color text,_font_family text,_font_size text,_language text,
 _rtl_layout boolean,_compact_mode boolean,_show_avatars boolean,_show_animations boolean,_notification_enabled boolean,
 _notification_importance text,_notification_sound boolean,_notification_vibrate boolean,
 _start_screen_path text DEFAULT '/',_visible_columns jsonb DEFAULT '{}'::jsonb,_max_discount_percent numeric DEFAULT 100,_feature_flags jsonb DEFAULT '{}'::jsonb
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF _theme_mode NOT IN('light','dark','system') THEN RAISE EXCEPTION 'وضع السمة غير صالح'; END IF;
  IF _font_size NOT IN('small','medium','large') THEN RAISE EXCEPTION 'حجم الخط غير صالح'; END IF;
  IF _language NOT IN('ar','en') THEN RAISE EXCEPTION 'اللغة غير صالحة'; END IF;
  IF _notification_importance NOT IN('low','normal','high','critical') THEN RAISE EXCEPTION 'أهمية الإشعارات غير صالحة'; END IF;
  IF _max_discount_percent IS NULL THEN _max_discount_percent:=100; END IF;
  IF _max_discount_percent<0 OR _max_discount_percent>100 THEN RAISE EXCEPTION 'نسبة الخصم القصوى غير صالحة'; END IF;
  INSERT INTO public.ui_theme_settings(user_id,theme_mode,primary_color,secondary_color,accent_color,font_family,font_size,language,rtl_layout,compact_mode,show_avatars,show_animations,notification_enabled,notification_importance,notification_sound,notification_vibrate,start_screen_path,visible_columns,max_discount_percent,feature_flags,updated_at)
  VALUES(auth.uid(),_theme_mode,_primary_color,_secondary_color,_accent_color,_font_family,_font_size,_language,_rtl_layout,_compact_mode,_show_avatars,_show_animations,_notification_enabled,_notification_importance,_notification_sound,_notification_vibrate,coalesce(nullif(btrim(_start_screen_path),''),'/'),coalesce(_visible_columns,'{}'::jsonb),_max_discount_percent,coalesce(_feature_flags,'{}'::jsonb),now())
  ON CONFLICT(user_id) DO UPDATE SET theme_mode=excluded.theme_mode,primary_color=excluded.primary_color,secondary_color=excluded.secondary_color,accent_color=excluded.accent_color,font_family=excluded.font_family,font_size=excluded.font_size,language=excluded.language,rtl_layout=excluded.rtl_layout,compact_mode=excluded.compact_mode,show_avatars=excluded.show_avatars,show_animations=excluded.show_animations,notification_enabled=excluded.notification_enabled,notification_importance=excluded.notification_importance,notification_sound=excluded.notification_sound,notification_vibrate=excluded.notification_vibrate,start_screen_path=excluded.start_screen_path,visible_columns=excluded.visible_columns,max_discount_percent=excluded.max_discount_percent,feature_flags=excluded.feature_flags,updated_at=now();
END $$;
REVOKE ALL ON FUNCTION public.save_ui_theme_settings(text,text,text,text,text,text,text,boolean,boolean,boolean,boolean,boolean,text,boolean,boolean,text,jsonb,numeric,jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_ui_theme_settings(text,text,text,text,text,text,text,boolean,boolean,boolean,boolean,boolean,text,boolean,boolean,text,jsonb,numeric,jsonb) TO authenticated;