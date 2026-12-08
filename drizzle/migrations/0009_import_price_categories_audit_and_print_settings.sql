CREATE TABLE IF NOT EXISTS public.price_categories (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  description text,
  multiplier numeric NOT NULL DEFAULT 1 CHECK (multiplier > 0),
  active boolean NOT NULL DEFAULT true,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS price_categories_active ON public.price_categories (active);
GRANT SELECT ON public.price_categories TO authenticated;
GRANT ALL ON public.price_categories TO service_role;
ALTER TABLE public.price_categories ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read price categories" ON public.price_categories FOR SELECT TO authenticated
  USING (public.employee_can(auth.uid(),'pages','sales_reps') OR public.employee_can(auth.uid(),'pages','sales') OR public.employee_can(auth.uid(),'pages','prices') OR public.employee_can(auth.uid(),'pages','reports'));

CREATE TABLE IF NOT EXISTS public.product_free_prices (
  product_id uuid NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  price_category_id uuid NOT NULL REFERENCES public.price_categories(id) ON DELETE CASCADE,
  free_price numeric NOT NULL CHECK (free_price >= 0),
  default_price numeric NOT NULL CHECK (default_price >= 0),
  price_difference numeric NOT NULL DEFAULT 0,
  updated_by uuid,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (product_id, price_category_id)
);
GRANT SELECT ON public.product_free_prices TO authenticated;
GRANT ALL ON public.product_free_prices TO service_role;
ALTER TABLE public.product_free_prices ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read product free prices" ON public.product_free_prices FOR SELECT TO authenticated
  USING (public.employee_can(auth.uid(),'pages','sales_reps') OR public.employee_can(auth.uid(),'pages','sales') OR public.employee_can(auth.uid(),'pages','prices') OR public.employee_can(auth.uid(),'pages','reports'));
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='price_categories') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.price_categories;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='product_free_prices') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.product_free_prices;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.set_product_free_price(
  _product_id uuid, _price_category_id uuid, _free_price numeric
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE default_price numeric; diff numeric;
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','sales')
     OR NOT public.employee_can(auth.uid(),'actions','sales.override_price') THEN
    RAISE EXCEPTION 'غير مصرح بتحديد السعر الحر؛ هذه صلاحية المدير فقط';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.products WHERE id=_product_id) THEN RAISE EXCEPTION 'الصنف غير موجود'; END IF;
  IF NOT EXISTS (SELECT 从来没有1 FROM public.price_categories WHERE id=_price_category_id AND active) THEN RAISE EXCEPTION 'فئة السعر غير موجودة أو غير نشطة'; END IF;
  IF _free_price IS NULL OR _free_price < 0 THEN RAISE EXCEPTION 'السعر غير صالح'; END IF;
  SELECT price INTO default_price FROM public.products WHERE id=_product_id;
  diff := _free_price - coalesce(default_price,0);
  INSERT INTO public.product_free_prices (product_id, price_category_id, free_price, default_price, price_difference, updated_by)
    VALUES (_product_id, _price_category_id, _free_price, coalesce(default_price,0), diff, auth.uid())
    ON CONFLICT (product_id, price_category_id) DO UPDATE
      SET free_price=excluded.free_price, default_price=excluded.default_price,
          price_difference=excluded.price_difference, updated_by=excluded.updated_by, updated_at=now();
END $$;
REVOKE ALL ON FUNCTION public.set_product_free_price(uuid,uuid,numeric) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.set_product_free_price(uuid,uuid,numeric) TO authenticated;

CREATE OR REPLACE FUNCTION public.employee_can(_user_id uuid, _kind text, _key text)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE cfg public.employee_permissions; manager boolean;
BEGIN
  IF _user_id IS NULL THEN RETURN false; END IF;
  IF public.has_role(_user_id, 'admin') THEN RETURN true; END IF;
  SELECT * INTO cfg FROM public.employee_permissions WHERE user_id = _user_id;
  IF FOUND THEN
    RETURN CASE _kind
      WHEN 'pages' THEN _key = ANY(cfg.pages)
      WHEN 'actions' THEN _key = ANY(cfg.actions)
      WHEN 'fields' THEN _key = ANY(cfg.fields)
      ELSE false
    END;
  END IF;
  manager := public.has_role(_user_id, 'storekeeper');
  IF _kind = 'fields' THEN RETURN true; END IF;
  IF _kind = 'pages' THEN
    RETURN _key = ANY(CASE WHEN manager
      THEN ARRAY['dashboard','inventory','purchases','prices','alerts','labels','catalog','stocktake','transfers','reorders','settings','sales','customers','cash','reports','suppliers','purchase_orders','returns','expenses','sales_reps','activity_log']
      ELSE ARRAY['dashboard','inventory','alerts','labels','catalog','sales','customers','cash','returns','expenses']
    END);
  END IF;
  IF _kind = 'actions' THEN
    RETURN _key = ANY(CASE WHEN manager
      THEN ARRAY['inventory.create','inventory.edit','inventory.import','inventory.export','prices.update','purchases.post','stocktake.adjust','transfers.post','reorders.receive','settings.manage','catalog.print','labels.print','sales.draft','sales.post','sales.override_price','customers.manage','cash.manage','cash.close','reports.view','suppliers.manage','purchase_orders.manage','returns.manage','expenses.manage','sales_reps.manage']
      ELSE ARRAY['inventory.export','catalog.print','labels.print','sales.draft','sales.post','customers.manage','cash.manage','returns.manage','expenses.manage']
    END);
  END IF;
  RETURN false;
END $$;

CREATE OR REPLACE FUNCTION public.audit_log_trigger() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE
  v_action text;
  v_details jsonb := '{}'::jsonb;
  v_id uuid;
BEGIN
  IF TG_OP = 'DELETE' THEN
    v_action := 'delete';
    v_details := jsonb_build_object('old', to_jsonb(OLD));
    v_id := OLD.id;
  ELSIF TG_OP = 'INSERT' THEN
    v_action := 'create';
    v_details := jsonb_build_object('new', to_jsonb(NEW));
    v_id := NEW.id;
  ELSIF TG_OP = 'UPDATE' THEN
    v_action := 'update';
    v_details := jsonb_build_object('old', to_jsonb(OLD), 'new', to_jsonb(NEW));
    v_id := NEW.id;
  END IF;
  PERFORM public.log_system_activity(v_action, TG_TABLE_NAME, v_id, v_details);
  RETURN COALESCE(NEW, OLD);
END $$;

DROP TRIGGER IF EXISTS trigger_audit_log_products ON public.products;
CREATE TRIGGER trigger_audit_log_products AFTER INSERT OR UPDATE OR DELETE ON public.products
  FOR EACH ROW EXECUTE FUNCTION public.audit_log_trigger();
DROP TRIGGER IF EXISTS trigger_audit_log_customers ON public.customers;
CREATE TRIGGER trigger_audit_log_customers AFTER INSERT OR UPDATE OR DELETE ON public.customers
  FOR EACH ROW EXECUTE FUNCTION public.audit_log_trigger();
DROP TRIGGER IF EXISTS trigger_audit_log_suppliers ON public.suppliers;
CREATE TRIGGER trigger_audit_log_suppliers AFTER INSERT OR UPDATE OR DELETE ON public.suppliers
  FOR EACH ROW EXECUTE FUNCTION public.audit_log_trigger();
DROP TRIGGER IF EXISTS trigger_audit_log_sales_invoices ON public.sales_invoices;
CREATE TRIGGER trigger_audit_log_sales_invoices AFTER INSERT OR UPDATE OR DELETE ON public.sales_invoices
  FOR EACH ROW EXECUTE FUNCTION public.audit_log_trigger();
DROP TRIGGER IF EXISTS trigger_audit_log_vouchers ON public.vouchers;
CREATE TRIGGER trigger_audit_log_vouchers AFTER INSERT OR UPDATE OR DELETE ON public.vouchers
  FOR EACH ROW EXECUTE FUNCTION public.audit_log_trigger();

CREATE TABLE IF NOT EXISTS public.sales_defaults (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  page_type text NOT NULL DEFAULT 'quick_sales' CHECK (page_type IN ('quick_sales', 'sales_invoice')),
  default_tier text NOT NULL DEFAULT 'price' CHECK (default_tier IN ('price_special','price','price_half','price_wholesale','price_bulk')),
  default_currency_code text NOT NULL DEFAULT 'YER' REFERENCES public.currencies(code),
  default_payment_method text NOT NULL DEFAULT 'نقدي YER',
  default_discount numeric NOT NULL DEFAULT 0 CHECK (default_discount >= 0),
  default_tax numeric NOT NULL DEFAULT 0 CHECK (default_tax >= 0),
  auto_print_receipt boolean NOT NULL DEFAULT false,
  print_printer_type text DEFAULT NULL CHECK (print_printer_type IN ('thermal','a4','a5','pos','none')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (page_type)
);
GRANT SELECT ON public.sales_defaults TO authenticated;
GRANT ALL ON public.sales_defaults TO service_role;
ALTER TABLE public.sales_defaults ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read sales defaults" ON public.sales_defaults FOR SELECT TO authenticated
  USING (public.employee_can(auth.uid(),'pages','sales') OR public.employee_can(auth.uid(),'pages','settings'));
INSERT INTO public.sales_defaults (page_type, default_tier, default_currency_code, default_payment_method, default_discount, default_tax, auto_print_receipt, print_printer_type)
VALUES ('quick_sales', 'price', 'YER', 'نقدي YER', 0, 0, false, NULL),
       ('sales_invoice', 'price', 'YER', 'نقدي YER', 0, 0, true, 'thermal')
ON CONFLICT (page_type) DO NOTHING;

CREATE OR REPLACE FUNCTION public.save_sales_defaults(
  _page_type text, _default_tier text, _default_currency_code text, _default_payment_method text,
  _default_discount numeric, _default_tax numeric, _auto_print_receipt boolean, _print_printer_type text
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','settings')
     OR NOT public.employee_can(auth.uid(),'actions','settings.manage') THEN RAISE EXCEPTION 'غير مصرح بتعديل إعدادات المبيعات'; END IF;
  IF _page_type NOT IN ('quick_sales','sales_invoice') THEN RAISE EXCEPTION 'نوع صفحة غير صالح'; END IF;
  IF _default_tier NOT IN ('price_special','price','price_half','price_wholesale','price_bulk') THEN RAISE EXCEPTION 'سعر افتراضي غير صالح'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.currencies WHERE code=_default_currency_code AND active) THEN RAISE EXCEPTION 'العملة غير موجودة أو غير نشطة'; END IF;
  IF _default_discount IS NULL OR _default_discount < 0 THEN RAISE EXCEPTION 'الخصم الافتراضي غير صالح'; END IF;
  IF _default_tax IS NULL OR _default_tax < 0 THEN RAISE EXCEPTION 'الضريبة الافتراضية غير صالحة'; END IF;
  IF _print_printer_type IS NOT NULL AND _print_printer_type NOT IN ('thermal','a4','a5','pos','none') THEN RAISE EXCEPTION 'نوع الطابعة غير صالح'; END IF;
  INSERT INTO public.sales_defaults (page_type, default_tier, default_currency_code, default_payment_method, default_discount, default_tax, auto_print_receipt, print_printer_type, updated_at)
  VALUES (_page_type, _default_tier, _default_currency_code, _default_payment_method, _default_discount, _default_tax, _auto_print_receipt, _print_printer_type, now())
  ON CONFLICT (page_type) DO UPDATE SET
    default_tier=excluded.default_tier, default_currency_code=excluded.default_currency_code,
    default_payment_method=excluded.default_payment_method, default_discount=excluded.default_discount,
    default_tax=excluded.default_tax, auto_print_receipt=excluded.auto_print_receipt,
    print_printer_type=excluded.print_printer_type, updated_at=now();
END $$;
REVOKE ALL ON FUNCTION public.save_sales_defaults(text,text,text,text,numeric,numeric,boolean,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_sales_defaults(text,text,text,text,numeric,numeric,boolean,text) TO authenticated;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='sales_defaults') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.sales_defaults;
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.print_settings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  document_type text NOT NULL DEFAULT 'invoice' CHECK (document_type IN ('invoice','receipt','voucher','label','report')),
  paper_size text NOT NULL DEFAULT 'a4' CHECK (paper_size IN ('a4','a5','receipt_80','receipt_58','pos_58','custom')),
  orientation text NOT NULL DEFAULT 'portrait' CHECK (orientation IN ('portrait','landscape')),
  margin_top numeric NOT NULL DEFAULT 10 CHECK (margin_top >= 0),
  margin_bottom numeric NOT NULL DEFAULT 10 CHECK (margin_bottom >= 0),
  margin_left numeric NOT NULL DEFAULT 10 CHECK (margin_left >= 0),
  margin_right numeric NOT NULL DEFAULT 10 CHECK (margin_right >= 0),
  font_family text NOT NULL DEFAULT 'Tahoma',
  font_size numeric NOT NULL DEFAULT 12 CHECK (font_size > 0 AND font_size <= 72),
  primary_color text NOT NULL DEFAULT '#000000',
  secondary_color text NOT NULL DEFAULT '#666666',
  accent_color text NOT NULL DEFAULT '#000000',
  show_logo boolean NOT NULL DEFAULT true,
  show_shop_name boolean NOT NULL DEFAULT true,
  show_shop_address boolean NOT NULL DEFAULT true,
  show_shop_phone boolean NOT NULL DEFAULT true,
  show_customer_info boolean NOT NULL DEFAULT true,
  show_items_table boolean NOT NULL DEFAULT true,
  show_totals boolean NOT NULL DEFAULT true,
  show_tax boolean NOT NULL DEFAULT true,
  show_discount boolean NOT NULL DEFAULT true,
  show_payment_method boolean NOT NULL DEFAULT true,
  show_date_time boolean NOT NULL DEFAULT true,
  show_qr_code boolean NOT NULL DEFAULT false,
  show_barcode boolean NOT NULL DEFAULT false,
  show_footer boolean NOT NULL DEFAULT true,
  footer_text text DEFAULT NULL,
  printer_type text DEFAULT NULL CHECK (printer_type IN ('thermal','a4','a5','pos','network','none')),
  copies numeric NOT NULL DEFAULT 1 CHECK (copies >= 1 AND copies <= 10),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (document_type)
);
GRANT SELECT ON public.print_settings TO authenticated;
GRANT ALL ON public.print_settings TO service_role;
ALTER TABLE public.print_settings ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read print settings" ON public.print_settings FOR SELECT TO authenticated
  USING (public.employee_can(auth.uid(),'pages','settings') OR public.employee_can(auth.uid(),'pages','sales') OR public.employee_can(auth.uid(),'pages','cash'));
INSERT INTO public.print_settings (document_type, paper_size, orientation, font_family, font_size, printer_type, copies) VALUES
  ('invoice', 'a4', 'portrait', 'Tahoma', 12, 'thermal', 1),
  ('receipt', 'receipt_80', 'portrait', 'Tahoma', 10, 'thermal', 1),
  ('voucher', 'a5', 'portrait', 'Tahoma', 12, 'a4', 1),
  ('label', 'a4', 'portrait', 'Tahoma', 10, 'thermal', 1),
  ('report', 'a4', 'portrait', 'Tahoma', 11, 'a4', 1)
ON CONFLICT (document_type) DO NOTHING;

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
REVOKE ALL ON FUNCTION public.save_print_settings(text,text,text,numeric,numeric,numeric,numeric,text,numeric,text,text,text,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,text,text,numeric) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_print_settings(text,text,text,numeric,numeric,numeric,numeric,text,numeric,text,text,text,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,boolean,text,text,numeric) TO authenticated;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='print_settings') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.print_settings;
  END IF;
END $$;

CREATE TABLE IF NOT EXISTS public.barcode_label_settings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  shop_name text NOT NULL DEFAULT '',
  product_name_field text NOT NULL DEFAULT 'name' CHECK (product_name_field IN ('name','code','model_no')),
  price_source text NOT NULL DEFAULT 'category' CHECK (price_source IN ('category','manual','none')),
  price_category text DEFAULT NULL CHECK (price_category IN ('price_special','price','price_half','price_wholesale','price_bulk')),
  custom_price numeric DEFAULT NULL CHECK (custom_price >= 0),
  title text NOT NULL DEFAULT '',
  show_logo boolean NOT NULL DEFAULT true,
  show_barcode_image boolean NOT NULL DEFAULT true,
  show_qr_code boolean NOT NULL DEFAULT false,
  label_width_mm numeric NOT NULL DEFAULT 50 CHECK (label_width_mm > 0),
  label_height_mm numeric NOT NULL DEFAULT 30 CHECK (label_height_mm > 0),
  labels_per_page numeric NOT NULL DEFAULT 10 CHECK (labels_per_page >= 1 AND labels_per_page <= 100),
  printer_type text DEFAULT NULL CHECK (printer_type IN ('thermal','a4','a5','pos','none')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
GRANT SELECT ON public.barcode_label_settings TO authenticated;
GRANT ALL ON public.barcode_label_settings TO service_role;
ALTER TABLE public.barcode_label_settings ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read barcode label settings" ON public.barcode_label_settings FOR SELECT TO authenticated
  USING (public.employee_can(auth.uid(),'pages','settings') OR public.employee_can(auth.uid(),'pages','labels'));
CREATE OR REPLACE FUNCTION public.save_barcode_label_settings(
  _shop_name text, _product_name_field text, _price_source text, _price_category text,
  _custom_price numeric, _title text, _show_logo boolean, _show_barcode_image boolean,
  _show_qr_code boolean, _label_width_mm numeric, _label_height_mm numeric,
  _labels_per_page numeric, _printer_type text
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','settings') OR NOT public.employee_can(auth.uid(),'actions','settings.manage') THEN RAISE EXCEPTION 'غير مصرح بتعديل إعدادات ملصقات الباركود'; END IF;
  IF _product_name_field NOT IN ('name','code','model_no') THEN RAISE EXCEPTION 'حقل اسم الصنف غير صالح'; END IF;
  IF _price_source NOT IN ('category','manual','none') THEN RAISE EXCEPTION 'مصدر السعر غير صالح'; END IF;
  IF _price_category IS NOT NULL AND _price_category NOT IN ('price_special','price','price_half','price_wholesale','price_bulk') THEN RAISE EXCEPTION 'فئة السعر غير صالحة'; END IF;
  IF _custom_price IS NOT NULL AND _custom_price < 0 THEN RAISE EXCEPTION 'السعر اليدوي غير صالح'; END IF;
  IF _label_width_mm IS NULL OR _label_width_mm <= 0 THEN RAISE EXCEPTION 'عرض الملصق غير صالح'; END IF;
  IF _label_height_mm IS NULL OR _label_height_mm <= 0 THEN RAISE EXCEPTION 'ارتفاع الملصق غير صالح'; END IF;
  IF _labels_per_page IS NULL OR _labels_per_page < 1 OR _labels_per_page > 100 THEN RAISE EXCEPTION 'عدد الملصقات في الصفحة غير صالح'; END IF;
  IF _printer_type IS NOT NULL AND _printer_type NOT IN ('thermal','a4','a5','pos','none') THEN RAISE EXCEPTION 'نوع الطابعة غير صالح'; END IF;
  INSERT INTO public.barcode_label_settings (
    shop_name, product_name_field, price_source, price_category, custom_price, title,
    show_logo, show_barcode_image, show_qr_code, label_width_mm, label_height_mm,
    labels_per_page, printer_type, updated_at
  ) VALUES (
    _shop_name, _product_name_field, _price_source, _price_category, _custom_price, _title,
    _show_logo, _show_barcode_image, _show_qr_code, _label_width_mm, _label_height_mm,
    _labels_per_page, _printer_type, now()
  )
  ON CONFLICT (id) DO UPDATE SET
    shop_name=excluded.shop_name, product_name_field=excluded.product_name_field,
    price_source=excluded.price_source, price_category=excluded.price_category,
    custom_price=excluded.custom_price, title=excluded.title, show_logo=excluded.show_logo,
    show_barcode_image=excluded.show_barcode_image, show_qr_code=excluded.show_qr_code,
    label_width_mm=excluded.label_width_mm, label_height_mm=excluded.label_height_mm,
    labels_per_page=excluded.labels_per_page, printer_type=excluded.printer_type, updated_at=now();
END $$;
REVOKE ALL ON FUNCTION public.save_barcode_label_settings(text,text,text,text,numeric,text,boolean,boolean,boolean,numeric,numeric,numeric,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_barcode_label_settings(text,text,text,text,numeric,text,boolean,boolean,boolean,numeric,numeric,numeric,text) TO authenticated;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='barcode_label_settings') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.barcode_label_settings;
  END IF;
END $$;