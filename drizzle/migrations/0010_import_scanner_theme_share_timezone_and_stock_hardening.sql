CREATE TABLE IF NOT EXISTS public.scanner_settings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  page_path text NOT NULL UNIQUE,
  scanner_action text NOT NULL DEFAULT 'find_product' CHECK (scanner_action IN ('find_product','add_to_cart','search_invoice','add_expense','add_stock_adjustment','open_page','none')),
  target_page text DEFAULT NULL,
  auto_execute boolean NOT NULL DEFAULT true,
  beep_on_scan boolean NOT NULL DEFAULT true,
  vibrate_on_scan boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT ON public.scanner_settings TO authenticated;
GRANT ALL ON public.scanner_settings TO service_role;
ALTER TABLE public.scanner_settings ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read scanner settings" ON public.scanner_settings FOR SELECT TO authenticated
  USING (public.employee_can(auth.uid(),'pages','settings') OR public.employee_can(auth.uid(),'pages','sales')
    OR public.employee_can(auth.uid(),'pages','inventory') OR public.employee_can(auth.uid(),'pages','stocktake')
    OR public.employee_can(auth.uid(),'pages','expenses'));
INSERT INTO public.scanner_settings (page_path, scanner_action, target_page, auto_execute, beep_on_scan, vibrate_on_scan) VALUES
  ('/sales', 'add_to_cart', NULL, true, true, false),
  ('/purchases', 'add_to_cart', NULL, true, true, false),
  ('/stocktake', 'find_product', NULL, true, true, false),
  ('/inventory', 'find_product', NULL, true, true, false),
  ('/expenses', 'none', NULL, false, true, false),
  ('/returns', 'find_product', NULL, true, true, false)
ON CONFLICT (page_path) DO NOTHING;
CREATE OR REPLACE FUNCTION public.save_scanner_settings(
  _page_path text, _scanner_action text, _target_page text,
  _auto_execute boolean, _beep_on_scan boolean, _vibrate_on_scan boolean
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','settings') OR NOT public.employee_can(auth.uid(),'actions','settings.manage') THEN RAISE EXCEPTION 'غير مصرح بتعديل إعدادات الماسح'; END IF;
  IF _scanner_action NOT IN ('find_product','add_to_cart','search_invoice','add_expense','add_stock_adjustment','open_page','none') THEN RAISE EXCEPTION 'إجراء الماسح غير صالح'; END IF;
  IF _scanner_action = 'open_page' AND _target_page IS NULL THEN RAISE EXCEPTION 'يجب تحديد صفحة الهدف عند اختيار إجراء فتح صفحة'; END IF;
  INSERT INTO public.scanner_settings (page_path, scanner_action, target_page, auto_execute, beep_on_scan, vibrate_on_scan, updated_at)
  VALUES (_page_path, _scanner_action, _target_page, _auto_execute, _beep_on_scan, _vibrate_on_scan, now())
  ON CONFLICT (page_path) DO UPDATE SET
    scanner_action=excluded.scanner_action, target_page=excluded.target_page,
    auto_execute=excluded.auto_execute, beep_on_scan=excluded.beep_on_scan,
    vibrate_on_scan=excluded.vibrate_on_scan, updated_at=now();
END $$;
REVOKE ALL ON FUNCTION public.save_scanner_settings(text,text,text,boolean,boolean,boolean) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_scanner_settings(text,text,text,boolean,boolean,boolean) TO authenticated;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='scanner_settings') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.scanner_settings;
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.ui_theme_settings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid,
  theme_mode text NOT NULL DEFAULT 'light' CHECK (theme_mode IN ('light','dark','system')),
  primary_color text NOT NULL DEFAULT '#0f172a',
  secondary_color text NOT NULL DEFAULT '#64748b',
  accent_color text NOT NULL DEFAULT '#3b82f6',
  font_family text NOT NULL DEFAULT 'Tahoma',
  font_size text NOT NULL DEFAULT 'medium' CHECK (font_size IN ('small','medium','large')),
  language text NOT NULL DEFAULT 'ar' CHECK (language IN ('ar','en')),
  rtl_layout boolean NOT NULL DEFAULT true,
  compact_mode boolean NOT NULL DEFAULT false,
  show_avatars boolean NOT NULL DEFAULT true,
  show_animations boolean NOT NULL DEFAULT true,
  notification_enabled boolean NOT NULL DEFAULT true,
  notification_importance text NOT NULL DEFAULT 'normal' CHECK (notification_importance IN ('low','normal','high','critical')),
  notification_sound boolean NOT NULL DEFAULT true,
  notification_vibrate boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id)
);
GRANT SELECT ON public.ui_theme_settings TO authenticated;
GRANT ALL ON public.ui_theme_settings TO service_role;
ALTER TABLE public.ui_theme_settings ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read ui theme settings" ON public.ui_theme_settings FOR SELECT TO authenticated
  USING ((select auth.uid()) = user_id OR public.employee_can((select auth.uid()),'pages','settings'));
CREATE POLICY "manage own ui theme settings" ON public.ui_theme_settings FOR ALL TO authenticated
  USING ((select auth.uid()) = user_id) WITH CHECK ((select auth.uid()) = user_id);
CREATE INDEX ui_theme_settings_user_idx ON public.ui_theme_settings(user_id);
CREATE OR REPLACE FUNCTION public.save_ui_theme_settings(
  _theme_mode text, _primary_color text, _secondary_color text, _accent_color text,
  _font_family text, _font_size text, _language text, _rtl_layout boolean,
  _compact_mode boolean, _show_avatars boolean, _show_animations boolean,
  _notification_enabled boolean, _notification_importance text,
  _notification_sound boolean, _notification_vibrate boolean
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF _theme_mode NOT IN ('light','dark','system') THEN RAISE EXCEPTION 'وضع السمة غير صالح'; END IF;
  IF _font_size NOT IN ('small','medium','large') THEN RAISE EXCEPTION 'حجم الخط غير صالح'; END IF;
  IF _language NOT IN ('ar','en') THEN RAISE EXCEPTION 'اللغة غير صالحة'; END IF;
  IF _notification_importance NOT IN ('low','normal','high','critical') THEN RAISE EXCEPTION 'أهمية الإشعارات غير صالحة'; END IF;
  INSERT INTO public.ui_theme_settings (
    user_id, theme_mode, primary_color, secondary_color, accent_color, font_family,
    font_size, language, rtl_layout, compact_mode, show_avatars, show_animations,
    notification_enabled, notification_importance, notification_sound, notification_vibrate, updated_at
  ) VALUES (
    auth.uid(), _theme_mode, _primary_color, _secondary_color, _accent_color, _font_family,
    _font_size, _language, _rtl_layout, _compact_mode, _show_avatars, _show_animations,
    _notification_enabled, _notification_importance, _notification_sound, _notification_vibrate, now()
  )
  ON CONFLICT (user_id) DO UPDATE SET
    theme_mode=excluded.theme_mode, primary_color=excluded.primary_color,
    secondary_color=excluded.secondary_color, accent_color=excluded.accent_color,
    font_family=excluded.font_family, font_size=excluded.font_size, language=excluded.language,
    rtl_layout=excluded.rtl_layout, compact_mode=excluded.compact_mode,
    show_avatars=excluded.show_avatars, show_animations=excluded.show_animations,
    notification_enabled=excluded.notification_enabled,
    notification_importance=excluded.notification_importance,
    notification_sound=excluded.notification_sound, notification_vibrate=excluded.notification_vibrate,
    updated_at=now();
END $$;
REVOKE ALL ON FUNCTION public.save_ui_theme_settings(text,text,text,text,text,text,text,boolean,boolean,boolean,boolean,boolean,text,boolean,boolean) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_ui_theme_settings(text,text,text,text,text,text,text,boolean,boolean,boolean,boolean,boolean,text,boolean,boolean) TO authenticated;

CREATE TABLE IF NOT EXISTS public.home_shortcuts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid,
  page_path text NOT NULL,
  label text NOT NULL DEFAULT '',
  icon text NOT NULL DEFAULT 'LayoutDashboard',
  sort_order integer NOT NULL DEFAULT 0,
  is_visible boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id, page_path)
);
GRANT SELECT ON public.home_shortcuts TO authenticated;
GRANT ALL ON public.home_shortcuts TO service_role;
ALTER TABLE public.home_shortcuts ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read home shortcuts" ON public.home_shortcuts FOR SELECT TO authenticated
  USING ((select auth.uid()) = user_id OR public        .employee_can((select auth.uid()),'pages','settings'));
CREATE POLICY "manage own home shortcuts" ON public.home_shortcuts FOR ALL TO authenticated
  USING ((select auth.uid()) = user_id) WITH CHECK ((select auth.uid()) = user_id);
CREATE INDEX home_shortcuts_user_idx ON public.home_shortcuts(user_id);
CREATE OR REPLACE FUNCTION public.add_home_shortcut(_page_path text, _label text, _icon text, _sort_order integer, _is_visible boolean)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE shortcut_id uuid;
BEGIN
  INSERT INTO public.home_shortcuts (user_id, page_path, label, icon, sort_order, is_visible)
  VALUES (auth.uid(), _page_path, _label, _icon, _sort_order, _is_visible) RETURNING id INTO shortcut_id;
  RETURN shortcut_id;
END $$;
CREATE OR REPLACE FUNCTION public.update_home_shortcut(_id uuid, _label text, _icon text, _sort_order integer, _is_visible boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  UPDATE public.home_shortcuts SET label=_label, icon=_icon, sort_order=_sort_order, is_visible=_is_visible, updated_at=now()
  WHERE id=_id AND user_id=auth.uid();
  IF NOT FOUND THEN RAISE EXCEPTION 'الاختصار غير موجود أو غير خاص بك'; END IF;
END $$;
CREATE OR REPLACE FUNCTION public.remove_home_shortcut(_id uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  DELETE FROM public.home_shortcuts WHERE id=_id AND user_id=auth.uid();
  IF NOT FOUND THEN RAISE EXCEPTION 'الاختصار غير موجود أو غير خاص بك'; END IF;
END $$;
REVOKE ALL ON FUNCTION public.add_home_shortcut(text,text,text,integer,boolean) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.update_home_shortcut(uuid,text,text,integer,boolean) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.remove_home_shortcut(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.add_home_shortcut(text,text,text,integer,boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_home_shortcut(uuid,text,text,integer,boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.remove_home_shortcut(uuid) TO authenticated;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='ui_theme_settings') THEN ALTER PUBLICATION supabase_realtime ADD TABLE public.ui_theme_settings; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='home_shortcuts') THEN ALTER PUBLICATION supabase_realtime ADD TABLE public.home_shortcuts; END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.share_settings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  document_type text NOT NULL DEFAULT 'invoice' CHECK (document_type IN ('invoice','receipt','voucher','quote')),
  auto_share boolean NOT NULL DEFAULT false,
  share_methods jsonb NOT NULL DEFAULT '[]'::jsonb,
  default_message text DEFAULT NULL,
  require_confirmation boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (document_type)
);
GRANT SELECT ON public.share_settings TO authenticated;
GRANT ALL ON public.share_settings TO service_role;
ALTER TABLE public.share_settings ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read share settings" ON public.share_settings FOR SELECT TO authenticated
  USING (public.employee_can((select auth.uid()),'pages','settings') OR public.employee_can((select auth.uid()),'pages','sales') OR public.employee_can((select auth.uid()),'pages','cash'));
INSERT INTO public.share_settings (document_type, auto_share, share_methods, default_message, require_confirmation) VALUES
  ('invoice', false, '["whatsapp","sms","email"]'::jsonb, 'فاتورة مبيعات مرفقة.', true),
  ('receipt', false, '["whatsapp","sms"]'::jsonb, 'إيصال استلام مرفق.', true),
  ('voucher', false, '["whatsapp","email"]'::jsonb, 'سند نقدي مرفق.', true),
  ('quote', false, '["whatsapp","sms","email"]'::jsonb, 'عرض سعر مرفق.', true)
ON CONFLICT (document_type) DO NOTHING;
CREATE OR REPLACE FUNCTION public.save_share_settings(
  _document_type text, _auto_share boolean, _share_methods jsonb,
  _default_message text, _require_confirmation boolean
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','settings') OR NOT public.employee_can(auth.uid(),'actions','settings.manage') THEN RAISE EXCEPTION 'غير مصرح بتعديل إعدادات المشاركة'; END IF;
  IF _document_type NOT IN ('invoice','receipt','voucher','quote') THEN RAISE EXCEPTION 'نوع وثيقة غير صالح'; END IF;
  IF _share_methods IS NOT NULL AND jsonb_typeof(_share_methods) <> 'array' THEN RAISE EXCEPTION 'طرق المشاركة يجب أن تكون مصفوفة'; END IF;
  INSERT INTO public.share_settings (document_type, auto_share, share_methods, default_message, require_confirmation, updated_at)
  VALUES (_document_type, _auto_share, _share_methods, _default_message, _require_confirmation, now())
  ON CONFLICT (document_type) DO UPDATE SET
    auto_share=excluded.auto_share, share_methods=excluded.share_methods,
    default_message=excluded.default_message, require_confirmation=excluded.require_confirmation,
    updated_at=now();
END $$;
REVOKE ALL ON FUNCTION public.save_share_settings(text,boolean,jsonb,text,boolean) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_share_settings(text,boolean,jsonb,text,boolean) TO authenticated;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='share_settings') THEN ALTER PUBLICATION supabase_realtime ADD TABLE public.share_settings; END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.system_timezone (
  id int PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  timezone text NOT NULL DEFAULT 'Asia/Aden',
  auto_detect boolean NOT NULL DEFAULT true,
  use_24h_format boolean NOT NULL DEFAULT true,
  date_format text NOT NULL DEFAULT 'DD/MM/YYYY' CHECK (date_format IN ('DD/MM/YYYY','MM/DD/YYYY','YYYY-MM-DD')),
  time_format text NOT NULL DEFAULT 'HH:mm' CHECK (time_format IN ('HH:mm','hh:mm A')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT ON public.system_timezone TO authenticated;
GRANT ALL ON public.system_timezone TO service_role;
ALTER TABLE public.system_timezone ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read system timezone" ON public.system_timezone FOR SELECT TO authenticated
  USING (public.employee_can((select auth.uid()),'pages','settings') OR public.employee_can((select auth.uid()),'pages','reports'));
INSERT INTO public.system_timezone (id, timezone, auto_detect, use_24h_format, date_format, time_format)
VALUES (1, 'Asia/Aden', true, true, 'DD/MM/YYYY', 'HH:mm') ON CONFLICT (id) DO NOTHING;
CREATE OR REPLACE FUNCTION public.save_system_timezone(
  _timezone text, _auto_detect boolean, _use_24h_format boolean, _date_format text, _time_format text
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','settings') OR NOT public.employee_can(auth.uid(),'actions','settings.manage') THEN RAISE EXCEPTION 'غير مصرح بتعديل التوقيت الزمني'; END IF;
  IF _date_format NOT IN ('DD/MM/YYYY','MM/DD/YYYY','YYYY-MM-DD') THEN RAISE EXCEPTION 'صيغة التاريخ غير صالحة'; END IF;
  IF _time_format NOT IN ('HH:mm','hh:mm A') THEN RAISE EXCEPTION 'صيغة الوقت غير صالحة'; END IF;
  INSERT INTO public.system_timezone (id, timezone, auto_detect, use_24h_format, date_format, time_format, updated_at)
  VALUES (1, _timezone, _auto_detect, _use_24h_format, _date_format, _time_format, now())
  ON CONFLICT (id) DO UPDATE SET timezone=excluded.timezone, auto_detect=excluded.auto_detect,
    use_24h_format=excluded.use_24h_format, date_format=excluded.date_format,
    time_format=excluded.time_format, updated_at=now();
END $$;
REVOKE ALL ON FUNCTION public.save_system_timezone(text,boolean,boolean,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_system_timezone(text,boolean,boolean,text,text) TO authenticated;
CREATE OR REPLACE FUNCTION public.employee_can(_user_id uuid, _kind text, _key text)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE cfg public.employee_permissions; manager boolean;
BEGIN
  IF _user_id IS NULL THEN RETURN false; END IF;
  IF public.has_role(_user_id, 'admin') THEN RETURN true; END IF;
  SELECT * INTO cfg FROM public.employee_permissions WHERE user_id = _user_id;
  IF FOUND THEN
    RETURN CASE _kind WHEN 'pages' THEN _key = ANY(cfg.pages) WHEN 'actions' THEN _key = ANY(cfg.actions) WHEN 'fields' THEN _key = ANY(cfg.fields) ELSE false END;
  END IF;
  manager := public.has_role(_user_id, 'storekeeper');
  IF _kind = 'fields' THEN RETURN true; END IF;
  IF _kind = 'pages' THEN
    RETURN _key = ANY(CASE WHEN manager
      THEN ARRAY['dashboard','inventory','purchases','prices','alerts','labels','catalog','stocktake','transfers','reorders','settings','sales','customers','cash','reports','suppliers','purchase_orders','returns','expenses','sales_reps','activity_log','print_settings','barcode_labels','scanner_settings','ui_theme','home_shortcuts','share_settings','system_timezone']
      ELSE ARRAY['dashboard','inventory','alerts','labels','catalog','sales','customers','cash','returns','expenses'] END);
  END IF;
  IF _kind = 'actions' THEN
    RETURN _key = ANY(CASE WHEN manager
      THEN ARRAY['inventory.create','inventory.edit','inventory.import','inventory.export','prices.update','purchases.post','stocktake.adjust','transfers.post','reorders.receive','settings.manage','catalog.print','labels.print','sales.draft','sales.post','sales.override_price','customers.manage','cash.manage','cash.close','reports.view','suppliers.manage','purchase_orders.manage','returns.manage','expenses.manage','sales_reps.manage']
      ELSE ARRAY['inventory.export','catalog.print','labels.print','sales.draft','sales.post','customers.manage','cash.manage','returns.manage','expenses.manage'] END);
  END IF;
  RETURN false;
END $$;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='system_timezone') THEN ALTER PUBLICATION supabase_realtime ADD TABLE public.system_timezone; END IF;
END $$;

UPDATE public.stock SET quantity = 0 WHERE quantity < 0;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname='stock_quantity_non_negative' AND conrelid='public.stock'::regclass) THEN
    ALTER TABLE public.stock ADD CONSTRAINT stock_quantity_non_negative CHECK (quantity >= 0);
  END IF;
END $$;
ALTER TABLE public.stock_movements ADD COLUMN IF NOT EXISTS operation_id uuid;
CREATE INDEX IF NOT EXISTS stock_movements_operation_id_idx ON public.stock_movements(operation_id);
CREATE INDEX IF NOT EXISTS stock_movements_kind_created_idx ON public.stock_movements(kind, created_at DESC);
ALTER TABLE public.offline_operation_receipts ADD COLUMN IF NOT EXISTS note text;
ALTER TABLE public.sales_invoices ADD COLUMN IF NOT EXISTS operation_id uuid UNIQUE;
CREATE INDEX IF NOT EXISTS sales_invoices_operation_id_idx ON public.sales_invoices(operation_id);
CREATE OR REPLACE FUNCTION public.set_stock(_product uuid, _warehouse uuid, _qty numeric, _kind text DEFAULT 'count', _operation_id uuid DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE old_qty numeric; delta numeric;
BEGIN
  IF NOT public.can_manage_stock(auth.uid()) THEN RAISE EXCEPTION 'غير مصرح'; END IF;
  IF _qty < 0 THEN RAISE EXCEPTION 'الكمية لا يمكن أن تكون سالبة'; END IF;
  SELECT quantity INTO old_qty FROM public.stock WHERE product_id=_product AND warehouse_id=_warehouse;
  IF old_qty IS DISTINCT FROM _qty THEN
    delta := _qty - coalesce(old_qty,0);
    INSERT INTO public.stock(product_id,warehouse_id,quantity,updated_at) VALUES(_product,_warehouse,_qty,now())
    ON CONFLICT(product_id,warehouse_id) DO UPDATE SET quantity=excluded.quantity,updated_at=now();
    INSERT INTO public.stock_movements(product_id,warehouse_id,kind,quantity,user_id,operation_id)
    VALUES(_product,_warehouse,_kind,delta,auth.uid(),_operation_id);
  ELSE
    UPDATE public.stock SET updated_at=now() WHERE product_id=_product AND warehouse_id=_warehouse;
  END IF;
END $$;
CREATE OR REPLACE FUNCTION public.set_stock_offline(_operation_id uuid, _product uuid, _warehouse uuid, _qty numeric, _kind text DEFAULT 'count')
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF EXISTS(SELECT 1 FROM public.offline_operation_receipts WHERE operation_id=_operation_id) THEN RETURN; END IF;
  INSERT INTO public.offline_operation_receipts(operation_id,operation_kind,user_id) VALUES(_operation_id,'set_stock_offline',auth.uid()) ON CONFLICT(operation_id) DO NOTHING;
  PERFORM public.set_stock(_product,_warehouse,_qty,coalesce(_kind,'count'),_operation_id);
END $$;
CREATE OR REPLACE FUNCTION public.set_stock_batch_offline(_operation_id uuid, _warehouse uuid, _kind text, _items jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE item jsonb;
BEGIN
  IF EXISTS(SELECT 1 FROM public.offline_operation_receipts WHERE operation_id=_operation_id) THEN RETURN; END IF;
  INSERT INTO public.offline_operation_receipts(operation_id,operation_kind,user_id) VALUES(_operation_id,'set_stock_batch_offline',auth.uid()) ON CONFLICT(operation_id) DO NOTHING;
  FOR item IN SELECT value FROM jsonb_array_elements(_items) LOOP
    PERFORM public.set_stock((item->>'product_id')::uuid,_warehouse,(item->>'quantity')::numeric,_kind,_operation_id);
  END LOOP;
END $$;
CREATE OR REPLACE FUNCTION public.transfer_shelf_stock_offline(_operation_id uuid, _product uuid, _from_wh uuid, _to_wh uuid, _qty numeric, _from_shelf text DEFAULT '', _to_shelf text DEFAULT '')
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF EXISTS(SELECT 1 FROM public.offline_operation_receipts WHERE operation_id=_operation_id) THEN RETURN; END IF;
  INSERT INTO public.offline_operation_receipts(operation_id,operation_kind,user_id,note)
  VALUES(_operation_id,'transfer_shelf_stock_offline',auth.uid(),concat(_from_shelf,' -> ',_to_shelf)) ON CONFLICT(operation_id) DO NOTHING;
  PERFORM public.transfer_stock(_product,_from_wh,_to_wh,_qty);
END $$;
REVOKE ALL ON FUNCTION public.set_stock(uuid,uuid,numeric,text,uuid) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.set_stock_offline(uuid,uuid,uuid,numeric,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.set_stock_batch_offline(uuid,uuid,text,jsonb) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.transfer_shelf_stock_offline(uuid,uuid,uuid,uuid,numeric,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.set_stock(uuid,uuid,numeric,text,uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_stock_offline(uuid,uuid,uuid,numeric,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_stock_batch_offline(uuid,uuid,text,jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.transfer_shelf_stock_offline(uuid,uuid,uuid,uuid,numeric,text,text) TO authenticated;
INSERT INTO public.warehouses(name) VALUES('المستودع الرئيسي'),('فرع المبيعات') ON CONFLICT(name) DO NOTHING;
INSERT INTO public.exchange_rates(currency_code,rate_to_yer)
SELECT code,expected_rate FROM (VALUES('YER',1),('SAR',140),('USD',532)) AS v(code,expected_rate)
WHERE NOT EXISTS(SELECT 1 FROM public.exchange_rates e WHERE e.currency_code=v.code);
DO $$ BEGIN
  IF NOT EXISTS(SELECT 1 FROM pg_publication_tables WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='offline_operation_receipts') THEN ALTER PUBLICATION supabase_realtime ADD TABLE public.offline_operation_receipts; END IF;
  IF NOT EXISTS(SELECT 1 FROM pg_publication_tables WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='warehouses') THEN ALTER PUBLICATION supabase_realtime ADD TABLE public.warehouses; END IF;
END $$;