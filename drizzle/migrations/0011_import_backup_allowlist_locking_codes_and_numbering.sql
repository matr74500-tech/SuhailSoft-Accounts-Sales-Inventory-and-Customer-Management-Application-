CREATE TABLE IF NOT EXISTS public.backup_allowed_tables(table_name text PRIMARY KEY, allowed boolean NOT NULL DEFAULT true, created_at timestamptz NOT NULL DEFAULT now());
GRANT SELECT ON public.backup_allowed_tables TO authenticated;
GRANT ALL ON public.backup_allowed_tables TO service_role;
ALTER TABLE public.backup_allowed_tables ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read backup allowlist" ON public.backup_allowed_tables FOR SELECT TO authenticated USING(true);
ALTER TABLE public.backups ADD COLUMN IF NOT EXISTS allowed_tables text[] NOT NULL DEFAULT ARRAY['app_settings','profiles','user_roles','employee_permissions','categories','units','custom_fields','warehouses','currencies','exchange_rates','products','stock','stock_minimums','stock_movements','purchase_invoices','purchase_items','purchase_orders','purchase_order_items','suppliers','product_suppliers','reorder_requests','customers','customer_payment_plans','sales_invoices','sales_items','vouchers','cash_transactions','daily_cash_closings'];
INSERT INTO public.backup_allowed_tables(table_name,allowed) VALUES
('app_settings',true),('profiles',true),('user_roles',true),('employee_permissions',true),('categories',true),('units',true),('custom_fields',true),('warehouses',true),('currencies',true),('exchange_rates',true),('products',true),('stock',true),('stock_minimums',true),('stock_movements',true),('purchase_invoices',true),('purchase_items',true),('purchase_orders',true),('purchase_order_items',true),('suppliers',true),('product_suppliers',true),('reorder_requests',true),('customers',true),('customer_payment_plans',true),('sales_invoices',true),('sales_items',true),('vouchers',true),('cash_transactions',true),('daily_cash_closings',true)
ON CONFLICT(table_name) DO UPDATE SET allowed=excluded.allowed;
ALTER TABLE public.app_settings ADD COLUMN IF NOT EXISTS backup_max_bytes bigint NOT NULL DEFAULT 4194304;
CREATE OR REPLACE FUNCTION public.backup_allowed_tables() RETURNS SETOF public.backup_allowed_tables LANGUAGE sql STABLE AS $$ SELECT table_name,allowed,created_at FROM public.backup_allowed_tables ORDER BY table_name $$;
CREATE OR REPLACE FUNCTION public.backup_create_if_allowed(_allowed_tables text[], _data jsonb, _user_id uuid, _size_bytes integer)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE id uuid;
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','settings') AND NOT public.has_role(auth.uid(),'admin') AND NOT public.has_role(auth.uid(),'storekeeper') THEN RAISE EXCEPTION 'غير مصرح بإنشاء النسخ الاحتياطية'; END IF;
  IF _user_id IS DISTINCT FROM auth.uid() THEN RAISE EXCEPTION 'غير مصرح بإنشاء نسخة لمستخدم آخر'; END IF;
  IF cardinality(_allowed_tables)=0 OR EXISTS(SELECT 1 FROM unnest(_allowed_tables) t WHERE NOT EXISTS(SELECT 1 FROM public.backup_allowed_tables a WHERE a.table_name=t AND a.allowed)) THEN RAISE EXCEPTION 'الجدول غير موجود في قائمة السماح'; END IF;
  IF _size_bytes > (SELECT backup_max_bytes FROM public.app_settings WHERE id=1) THEN RAISE EXCEPTION 'حجم النسخة الاحتياطية أكبر من الحد المسموح'; END IF;
  INSERT INTO public.backups(allowed_tables,data,user_id,size_bytes) VALUES(_allowed_tables,_data,_user_id,_size_bytes) RETURNING id INTO id;
  RETURN id;
END $$;
REVOKE ALL ON FUNCTION public.backup_create_if_allowed(text[],jsonb,uuid,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.backup_create_if_allowed(text[],jsonb,uuid,integer) TO authenticated;
CREATE TABLE IF NOT EXISTS public.offline_rpc_allowlist(rpc_name text PRIMARY KEY, allowed boolean NOT NULL DEFAULT true, created_at timestamptz NOT NULL DEFAULT now());
GRANT SELECT ON public.offline_rpc_allowlist TO authenticated;
GRANT ALL ON public.offline_rpc_allowlist TO service_role;
ALTER TABLE public.offline_rpc_allowlist ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read offline rpc allowlist" ON public.offline_rpc_allowlist FOR SELECT TO authenticated USING(true);
CREATE OR REPLACE FUNCTION public.is_offline_rpc_allowed(_rpc_name text) RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT coalesce((SELECT allowed FROM public.offline_rpc_allowlist WHERE rpc_name=_rpc_name),false) $$;

CREATE OR REPLACE FUNCTION public.lock_stock_for_update(_product uuid, _warehouse uuid) RETURNS void LANGUAGE sql AS $$ SELECT pg_advisory_xact_lock(hashtextextended('stock:'||_product::text||':'||_warehouse::text,0)); $$;
CREATE OR REPLACE FUNCTION public.set_stock(_product uuid, _warehouse uuid, _qty numeric, _kind text DEFAULT 'count', _operation_id uuid DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE old_qty numeric; delta numeric;
BEGIN
  IF NOT public.can_manage_stock(auth.uid()) THEN RAISE EXCEPTION 'غير مصرح'; END IF;
  PERFORM public.lock_stock_for_update(_product,_warehouse);
  IF _qty<0 THEN RAISE EXCEPTION 'الكمية لا يمكن أن تكون سالبة'; END IF;
  SELECT quantity INTO old_qty FROM public.stock WHERE product_id=_product AND warehouse_id=_warehouse FOR UPDATE;
  IF old_qty IS DISTINCT FROM _qty THEN
    delta:=_qty-coalesce(old_qty,0);
    INSERT INTO public.stock(product_id,warehouse_id,quantity,updated_at) VALUES(_product,_warehouse,_qty,now()) ON CONFLICT(product_id,warehouse_id) DO UPDATE SET quantity=excluded.quantity,updated_at=now();
    INSERT INTO public.stock_movements(product_id,warehouse_id,kind,quantity,user_id,operation_id) VALUES(_product,_warehouse,_kind,delta,auth.uid(),_operation_id);
  ELSE UPDATE public.stock SET updated_at=now() WHERE product_id=_product AND warehouse_id=_warehouse; END IF;
END $$;
CREATE OR REPLACE FUNCTION public.transfer_stock(_product uuid,_from uuid,_to uuid,_qty numeric)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE avail numeric;
BEGIN
  IF NOT public.can_manage_stock(auth.uid()) THEN RAISE EXCEPTION 'غير مصرح'; END IF;
  PERFORM public.lock_stock_for_update(_product,_from);
  IF _qty<=0 THEN RAISE EXCEPTION 'الكمية يجب أن تكون أكبر من صفر'; END IF;
  IF _from=_to THEN RAISE EXCEPTION 'اختر مستودعين مختلفين'; END IF;
  SELECT quantity INTO avail FROM public.stock WHERE product_id=_product AND warehouse_id=_from FOR UPDATE;
  IF coalesce(avail,0)<_qty THEN RAISE EXCEPTION 'الكمية المتوفرة غير كافية'; END IF;
  UPDATE public.stock SET quantity=quantity-_qty,updated_at=now() WHERE product_id=_product AND warehouse_id=_from;
  INSERT INTO public.stock(product_id,warehouse_id,quantity) VALUES(_product,_to,_qty) ON CONFLICT(product_id,warehouse_id) DO UPDATE SET quantity=public.stock.quantity+excluded.quantity,updated_at=now();
END $$;
CREATE OR REPLACE FUNCTION public.receive_reorder(_id uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE r record;
BEGIN
  IF NOT public.can_manage_stock(auth.uid()) THEN RAISE EXCEPTION 'غير مصرح'; END IF;
  SELECT * INTO r FROM public.reorder_requests WHERE id=_id AND status='pending' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'الطلب غير موجود'; END IF;
  UPDATE public.reorder_requests SET status='received',received_at=now() WHERE id=_id;
  INSERT INTO public.stock(product_id,warehouse_id,quantity) VALUES(r.product_id,r.warehouse_id,r.quantity) ON CONFLICT(product_id,warehouse_id) DO UPDATE SET quantity=public.stock.quantity+excluded.quantity,updated_at=now();
END $$;
CREATE OR REPLACE FUNCTION public.set_stock_offline(_operation_id uuid,_product uuid,_warehouse uuid,_qty numeric,_kind text DEFAULT 'count')
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF NOT public.has_role(auth.uid(),'storekeeper') AND NOT public.has_role(auth.uid(),'admin') THEN RAISE EXCEPTION 'غير مصرح بتشغيل الأوفلاين'; END IF;
  PERFORM public.lock_stock_for_update(_product,_warehouse);
  IF EXISTS(SELECT 1 FROM public.offline_operation_receipts WHERE operation_id=_operation_id) THEN RETURN; END IF;
  INSERT INTO public.offline_operation_receipts(operation_id,operation_kind,user_id) VALUES(_operation_id,'set_stock_offline',auth.uid()) ON CONFLICT(operation_id) DO NOTHING;
  PERFORM public.set_stock(_product,_warehouse,_qty,coalesce(_kind,'count'),_operation_id);
END $$;
CREATE OR REPLACE FUNCTION public.set_stock_batch_offline(_operation_id uuid,_warehouse uuid,_kind text,_items jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE item jsonb;
BEGIN
  IF NOT public.has_role(auth.uid(),'storekeeper') AND NOT public.has_role(auth.uid(),'admin') THEN RAISE EXCEPTION 'غير مصرح بتشغيل الأوفلاين'; END IF;
  PERFORM pg_advisory_xact_lock(hashtext('set_stock_batch_offline:'||_operation_id::text));
  IF EXISTS(SELECT 1 FROM public.offline_operation_receipts WHERE operation_id=_operation_id) THEN RETURN; END IF;
  INSERT INTO public.offline_operation_receipts(operation_id,operation_kind,user_id) VALUES(_operation_id,'set_stock_batch_offline',auth.uid()) ON CONFLICT(operation_id) DO NOTHING;
  FOR item IN SELECT value FROM jsonb_array_elements(_items) LOOP PERFORM public.set_stock((item->>'product_id')::uuid,_warehouse,(item->>'quantity')::numeric,_kind,_operation_id); END LOOP;
END $$;
CREATE OR REPLACE FUNCTION public.transfer_shelf_stock_offline(_operation_id uuid,_product uuid,_from_wh uuid,_to_wh uuid,_qty numeric,_from_shelf text DEFAULT '',_to_shelf text DEFAULT '')
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF NOT public.has_role(auth.uid(),'storekeeper') AND NOT public.has_role(auth.uid(),'admin') THEN RAISE EXCEPTION 'غير مصرح بتشغيل الأوفلاين'; END IF;
  PERFORM public.lock_stock_for_update(_product,_from_wh);
  IF EXISTS(SELECT 1 FROM public.offline_operation_receipts WHERE operation_id=_operation_id) THEN RETURN; END IF;
  INSERT INTO public.offline_operation_receipts(operation_id,operation_kind,user_id,note) VALUES(_operation_id,'transfer_shelf_stock_offline',auth.uid(),concat(_from_shelf,' -> ',_to_shelf)) ON CONFLICT(operation_id) DO NOTHING;
  PERFORM public.transfer_stock(_product,_from_wh,_to_wh,_qty);
END $$;
REVOKE ALL ON FUNCTION public.set_stock(uuid,uuid,numeric,text,uuid) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.transfer_stock(uuid,uuid,uuid,numeric) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.receive_reorder(uuid) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.set_stock_offline(uuid,uuid,uuid,numeric,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.set_stock_batch_offline(uuid,uuid,text,jsonb) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.transfer_shelf_stock_offline(uuid,uuid,uuid,uuid,numeric,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.set_stock(uuid,uuid,numeric,text,uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.transfer_stock(uuid,uuid,uuid,numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.receive_reorder(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_stock_offline(uuid,uuid,uuid,numeric,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_stock_batch_offline(uuid,uuid,text,jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.transfer_shelf_stock_offline(uuid,uuid,uuid,uuid,numeric,text,text) TO authenticated;
CREATE TABLE IF NOT EXISTS public.offline_rpc_failures(operation_id uuid PRIMARY KEY REFERENCES public.offline_operation_receipts(operation_id) ON DELETE CASCADE, attempts integer NOT NULL DEFAULT 0, last_attempted_at timestamptz NOT NULL DEFAULT now());
GRANT SELECT,INSERT,UPDATE ON public.offline_rpc_failures TO authenticated;
GRANT ALL ON public.offline_rpc_failures TO service_role;
ALTER TABLE public.offline_rpc_failures ENABLE ROW LEVEL SECURITY;
CREATE POLICY "users manage own failures" ON public.offline_rpc_failures FOR ALL TO authenticated
USING(operation_id IN(SELECT operation_id FROM public.offline_operation_receipts WHERE user_id=(select auth.uid())))
WITH CHECK(operation_id IN(SELECT operation_id FROM public.offline_operation_receipts WHERE user_id=(select auth.uid())));
CREATE INDEX IF NOT EXISTS offline_rpc_failures_attempts_idx ON public.offline_rpc_failures(attempts,last_attempted_at);

ALTER TABLE public.customers ADD COLUMN IF NOT EXISTS code text;
CREATE UNIQUE INDEX IF NOT EXISTS customers_code_unique ON public.customers(code) WHERE code IS NOT NULL;
ALTER TABLE public.suppliers ADD COLUMN IF NOT EXISTS code text;
CREATE UNIQUE INDEX IF NOT EXISTS suppliers_code_unique ON public.suppliers(code) WHERE code IS NOT NULL;
CREATE OR REPLACE FUNCTION public.next_customer_code() RETURNS text LANGUAGE plpgsql AS $$
DECLARE max_num int;
BEGIN SELECT coalesce(max((substring(code from 'C-(\d+)'))::int),1000) INTO max_num FROM public.customers WHERE code LIKE 'C-%'; RETURN 'C-'||(max_num+1); END $$;
CREATE OR REPLACE FUNCTION public.next_supplier_code() RETURNS text LANGUAGE plpgsql AS $$
DECLARE max_num int;
BEGIN SELECT coalesce(max((substring(code from 'S-(\d+)'))::int),1000) INTO max_num FROM public.suppliers WHERE code LIKE 'S-%'; RETURN 'S-'||(max_num+1); END $$;
DO $$ DECLARE r record; i int:=1001; BEGIN FOR r IN SELECT id FROM public.customers WHERE code IS NULL ORDER BY name LOOP UPDATE public.customers SET code='C-'||i WHERE id=r.id; i:=i+1; END LOOP; END $$;
DO $$ DECLARE r record; i int:=1001; BEGIN FOR r IN SELECT id FROM public.suppliers WHERE code IS NULL ORDER BY name LOOP UPDATE public.suppliers SET code='S-'||i WHERE id=r.id; i:=i+1; END LOOP; END $$;
CREATE OR REPLACE FUNCTION public.set_customer_code_on_insert() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN IF NEW.code IS NULL THEN NEW.code:=public.next_customer_code(); END IF; RETURN NEW; END $$;
DROP TRIGGER IF EXISTS trigger_set_customer_code_on_insert ON public.customers;
CREATE TRIGGER trigger_set_customer_code_on_insert BEFORE INSERT ON public.customers FOR EACH ROW EXECUTE FUNCTION public.set_customer_code_on_insert();
CREATE OR REPLACE FUNCTION public.set_supplier_code_on_insert() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN IF NEW.code IS NULL THEN NEW.code:=public.next_supplier_code(); END IF; RETURN NEW; END $$;
DROP TRIGGER IF EXISTS trigger_set_supplier_code_on_insert ON public.suppliers;
CREATE TRIGGER trigger_set_supplier_code_on_insert BEFORE INSERT ON public.suppliers FOR EACH ROW EXECUTE FUNCTION public.set_supplier_code_on_insert();
CREATE OR REPLACE FUNCTION public.save_customer(_id uuid,_name text,_phone text,_secondary_phone text,_address text,_customer_type text,_credit_limit_yer numeric,_inactive_alert_enabled boolean,_code text DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE customer_id uuid;
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','customers') OR NOT public.employee_can(auth.uid(),'actions','customers.manage') THEN RAISE EXCEPTION 'غير مصرح بإدارة العملاء'; END IF;
  IF nullif(btrim(_name),'') IS NULL OR _customer_type NOT IN('cash','credit','wholesale') OR _credit_limit_yer<0 THEN RAISE EXCEPTION 'بيانات العميل غير صالحة'; END IF;
  IF _id IS NULL THEN
    INSERT INTO public.customers(name,phone,secondary_phone,address,customer_type,credit_limit_yer,inactive_alert_enabled,code)
    VALUES(btrim(_name),btrim(coalesce(_phone,'')),nullif(btrim(_secondary_phone),''),btrim(coalesce(_address,'')),_customer_type,_credit_limit_yer,coalesce(_inactive_alert_enabled,true),nullif(btrim(_code),'')) RETURNING id INTO customer_id;
  ELSE
    UPDATE public.customers SET name=btrim(_name),phone=btrim(coalesce(_phone,'')),secondary_phone=nullif(btrim(_secondary_phone),''),address=btrim(coalesce(_address,'')),customer_type=_customer_type,credit_limit_yer=_credit_limit_yer,inactive_alert_enabled=coalesce(_inactive_alert_enabled,true),code=coalesce(nullif(btrim(_code),''),code),updated_at=now() WHERE id=_id AND active RETURNING id INTO customer_id;
    IF customer_id IS NULL THEN RAISE EXCEPTION 'العميل غير موجود أو غير نشط'; END IF;
  END IF;
  RETURN customer_id;
END $$;
CREATE OR REPLACE FUNCTION public.save_supplier(_id uuid,_name text,_phone text,_address text,_notes text,_code text DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE supplier_id uuid;
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','suppliers') OR NOT public.employee_can(auth.uid(),'actions','suppliers.manage') THEN RAISE EXCEPTION 'غير مصرح بإدارة الموردين'; END IF;
  IF nullif(btrim(_name),'') IS NULL THEN RAISE EXCEPTION 'اسم المورد مطلوب'; END IF;
  IF _id IS NULL THEN
    INSERT INTO public.suppliers(name,phone,address,notes,code) VALUES(btrim(_name),btrim(coalesce(_phone,'')),btrim(coalesce(_address,'')),nullif(btrim(_notes),''),nullif(btrim(_code),'')) RETURNING id INTO supplier_id;
  ELSE
    UPDATE public.suppliers SET name=btrim(_name),phone=btrim(coalesce(_phone,'')),address=btrim(coalesce(_address,'')),notes=nullif(btrim(_notes),''),code=coalesce(nullif(btrim(_code),''),code),updated_at=now() WHERE id=_id AND active RETURNING id INTO supplier_id;
    IF supplier_id IS NULL THEN RAISE EXCEPTION 'المورد غير موجود أو غير نشط'; END IF;
  END IF;
  RETURN supplier_id;
END $$;
CREATE OR REPLACE FUNCTION public.save_supplier_offline(_operation_id uuid,_id uuid,_name text,_phone text,_address text,_notes text,_code text DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE result uuid;
BEGIN
  IF EXISTS(SELECT 1 FROM public.offline_operation_receipts WHERE operation_id=_operation_id) THEN RETURN _id; END IF;
  INSERT INTO public.offline_operation_receipts(operation_id,operation_kind,user_id) VALUES(_operation_id,'save_supplier',auth.uid());
  result:=public.save_supplier(_id,_name,_phone,_address,_notes,_code); RETURN result;
END $$;
REVOKE ALL ON FUNCTION public.save_customer(uuid,text,text,text,text,text,numeric,boolean,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.save_supplier(uuid,text,text,text,text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.save_supplier_offline(uuid,uuid,text,text,text,text,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_customer(uuid,text,text,text,text,text,numeric,boolean,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_supplier(uuid,text,text,text,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_supplier_offline(uuid,uuid,text,text,text,text,text) TO authenticated;

CREATE TABLE IF NOT EXISTS public.sales_settings(
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  default_customer_id uuid REFERENCES public.customers(id) ON DELETE SET NULL,
  default_warehouse_id uuid REFERENCES public.warehouses(id) ON DELETE SET NULL,
  is_customer_required boolean NOT NULL DEFAULT false,
  is_warehouse_required boolean NOT NULL DEFAULT false,
  apply_to_quick_sales boolean NOT NULL DEFAULT true,
  apply_to_new_invoice boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS sales_settings_singleton_idx ON public.sales_settings((true));
GRANT SELECT,INSERT,UPDATE ON public.sales_settings TO authenticated;
GRANT ALL ON public.sales_settings TO service_role;
ALTER TABLE public.sales_settings ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read sales settings" ON public.sales_settings FOR SELECT TO authenticated USING(public.employee_can((select auth.uid()),'pages','sales') OR public.employee_can((select auth.uid()),'pages','settings'));
CREATE POLICY "manage sales settings" ON public.sales_settings FOR ALL TO authenticated
USING(public.employee_can((select auth.uid()),'pages','settings') AND public.employee_can((select auth.uid()),'actions','settings.manage'))
WITH CHECK(public.employee_can((select auth.uid()),'pages','settings') AND public.employee_can((select auth.uid()),'actions','settings.manage'));
ALTER TABLE public.sales_settings
ADD COLUMN IF NOT EXISTS default_currency_code text REFERENCES public.currencies(code),
ADD COLUMN IF NOT EXISTS is_currency_required boolean NOT NULL DEFAULT false,
ADD COLUMN IF NOT EXISTS default_payment_method text,
ADD COLUMN IF NOT EXISTS is_payment_method_required boolean NOT NULL DEFAULT false,
ADD COLUMN IF NOT EXISTS auto_add_on_scan boolean NOT NULL DEFAULT true;
CREATE OR REPLACE FUNCTION public.set_sales_settings_updated_at() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN NEW.updated_at=now(); RETURN NEW; END $$;
DROP TRIGGER IF EXISTS trg_sales_settings_updated_at ON public.sales_settings;
CREATE TRIGGER trg_sales_settings_updated_at BEFORE UPDATE ON public.sales_settings FOR EACH ROW EXECUTE FUNCTION public.set_sales_settings_updated_at();
ALTER TABLE public.sales_defaults ADD COLUMN IF NOT EXISTS auto_add_on_scan boolean NOT NULL DEFAULT true;
ALTER TABLE public.sales_items
ADD COLUMN IF NOT EXISTS warehouse_id uuid REFERENCES public.warehouses(id) ON DELETE SET NULL,
ADD COLUMN IF NOT EXISTS unit_name text,
ADD COLUMN IF NOT EXISTS bonus_qty numeric NOT NULL DEFAULT 0 CHECK(bonus_qty>=0),
ADD COLUMN IF NOT EXISTS line_discount_yer numeric NOT NULL DEFAULT 0 CHECK(line_discount_yer>=0),
ADD COLUMN IF NOT EXISTS line_tax_yer numeric NOT NULL DEFAULT 0 CHECK(line_tax_yer>=0),
ADD COLUMN IF NOT EXISTS note text;
CREATE INDEX IF NOT EXISTS sales_items_warehouse_idx ON public.sales_items(warehouse_id);
ALTER TABLE public.stock_movements DROP CONSTRAINT IF EXISTS stock_movements_kind_check;
ALTER TABLE public.stock_movements ADD CONSTRAINT stock_movements_kind_check CHECK(kind IN('count','purchase','sale','transfer_in','transfer_out','restock','adjustment','shelf_in','shelf_out','return_in','return_out','رصيد افتتاحي','initial'));
CREATE OR REPLACE FUNCTION public.set_initial_stocks(_product uuid,_balances jsonb) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE item jsonb; warehouse_id uuid; quantity numeric;
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','inventory') OR NOT public.employee_can(auth.uid(),'actions','inventory.create') OR NOT public.employee_can(auth.uid(),'actions','stocktake.adjust') OR NOT public.employee_can(auth.uid(),'fields','quantity') THEN RAISE EXCEPTION 'غير مصرح بإدخال أرصدة افتتاحية'; END IF;
  IF NOT EXISTS(SELECT 1 FROM public.products WHERE id=_product) OR jsonb_typeof(_balances)<>'array' THEN RAISE EXCEPTION 'بيانات الأرصدة الافتتاحية غير صالحة'; END IF;
  FOR item IN SELECT value FROM jsonb_array_elements(_balances) LOOP
    warehouse_id:=(item->>'warehouse_id')::uuid; quantity:=(item->>'quantity')::numeric;
    IF warehouse_id IS NULL OR quantity IS NULL OR quantity<0 OR NOT EXISTS(SELECT 1 FROM public.warehouses WHERE id=warehouse_id) THEN RAISE EXCEPTION 'المستودع أو الكمية غير صالح'; END IF;
    IF quantity>0 THEN PERFORM public.set_stock(_product,warehouse_id,quantity,'count'::text,NULL::uuid); END IF;
  END LOOP;
END $$;
REVOKE ALL ON FUNCTION public.set_initial_stocks(uuid,jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.set_initial_stocks(uuid,jsonb) TO authenticated;
CREATE OR REPLACE FUNCTION public.save_sales_defaults(_page_type text,_default_tier text,_default_currency_code text,_default_payment_method text,_default_discount numeric,_default_tax numeric,_auto_print_receipt boolean,_print_printer_type text,_auto_add_on_scan boolean DEFAULT true)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','settings') OR NOT public.employee_can(auth.uid(),'actions','settings.manage') THEN RAISE EXCEPTION 'غير مصرح بتعديل إعدادات المبيعات'; END IF;
  IF _page_type NOT IN('quick_sales','sales_invoice') OR _default_tier NOT IN('price_special','price','price_half','price_wholesale','price_bulk') THEN RAISE EXCEPTION 'إعدادات غير صالحة'; END IF;
  IF NOT EXISTS(SELECT 1 FROM public.currencies WHERE code=_default_currency_code AND active) THEN RAISE EXCEPTION 'العملة غير موجودة أو غير نشطة'; END IF;
  IF coalesce(_default_discount,-1)<0 OR coalesce(_default_tax,-1)<0 THEN RAISE EXCEPTION 'الخصم أو الضريبة غير صالحة'; END IF;
  INSERT INTO public.sales_defaults(page_type,default_tier,default_currency_code,default_payment_method,default_discount,default_tax,auto_print_receipt,print_printer_type,auto_add_on_scan,updated_at)
  VALUES(_page_type,_default_tier,_default_currency_code,_default_payment_method,_default_discount,_default_tax,_auto_print_receipt,_print_printer_type,coalesce(_auto_add_on_scan,true),now())
  ON CONFLICT(page_type) DO UPDATE SET default_tier=excluded.default_tier,default_currency_code=excluded.default_currency_code,default_payment_method=excluded.default_payment_method,default_discount=excluded.default_discount,default_tax=excluded.default_tax,auto_print_receipt=excluded.auto_print_receipt,print_printer_type=excluded.print_printer_type,auto_add_on_scan=excluded.auto_add_on_scan,updated_at=now();
END $$;
REVOKE ALL ON FUNCTION public.save_sales_defaults(text,text,text,text,numeric,numeric,boolean,text,boolean) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_sales_defaults(text,text,text,text,numeric,numeric,boolean,text,boolean) TO authenticated;

CREATE TABLE IF NOT EXISTS public.document_numbering_settings(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), document_type text NOT NULL UNIQUE CHECK(document_type IN('sales_invoice','sales_return','voucher_receipt','voucher_payment','purchase_invoice','purchase_return','purchase_order','quotation')),
 prefix text NOT NULL DEFAULT '', suffix text NOT NULL DEFAULT '', pad_length integer NOT NULL DEFAULT 6 CHECK(pad_length>=1 AND pad_length<=12),
 reset_policy text NOT NULL DEFAULT 'never' CHECK(reset_policy IN('never','yearly','monthly','daily')), start_number bigint NOT NULL DEFAULT 1 CHECK(start_number>=0),
 allow_manual_edit boolean NOT NULL DEFAULT false, include_branch boolean NOT NULL DEFAULT false, include_user boolean NOT NULL DEFAULT false,
 include_year boolean NOT NULL DEFAULT true, include_month boolean NOT NULL DEFAULT false, branch_label text NOT NULL DEFAULT '',
 created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now());
GRANT SELECT,INSERT,UPDATE,DELETE ON public.document_numbering_settings TO authenticated;
GRANT ALL ON public.document_numbering_settings TO service_role;
ALTER TABLE public.document_numbering_settings ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read document numbering" ON public.document_numbering_settings FOR SELECT TO authenticated USING(public.employee_can((select auth.uid()),'pages','settings') OR public.employee_can((select auth.uid()),'pages','sales'));
CREATE POLICY "manage document numbering" ON public.document_numbering_settings FOR ALL TO authenticated USING(public.employee_can((select auth.uid()),'pages','settings') AND public.employee_can((select auth.uid()),'actions','settings.manage')) WITH CHECK(public.employee_can((select auth.uid()),'pages','settings') AND public.employee_can((select auth.uid()),'actions','settings.manage'));
CREATE TABLE IF NOT EXISTS public.document_number_sequences(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),document_type text NOT NULL,scope_key text NOT NULL DEFAULT 'default',last_value bigint NOT NULL DEFAULT 0,updated_at timestamptz NOT NULL DEFAULT now(),UNIQUE(document_type,scope_key));
GRANT SELECT,INSERT,UPDATE,DELETE ON public.document_number_sequences TO authenticated;
GRANT ALL ON public.document_number_sequences TO service_role;
ALTER TABLE public.document_number_sequences ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read document number sequences" ON public.document_number_sequences FOR SELECT TO authenticated USING(public.employee_can((select auth.uid()),'pages','settings'));
CREATE POLICY "manage document number sequences" ON public.document_number_sequences FOR ALL TO authenticated USING(public.employee_can((select auth.uid()),'pages','settings') AND public.employee_can((select auth.uid()),'actions','settings.manage')) WITH CHECK(public.employee_can((select auth.uid()),'pages','settings') AND public.employee_can((select auth.uid()),'actions','settings.manage'));
INSERT INTO public.document_numbering_settings(document_type,prefix,include_year,include_month,pad_length,reset_policy) VALUES
('sales_invoice','INV-',true,false,6,'never'),('sales_return','SR-',true,false,6,'never'),('voucher_receipt','RV-',true,false,6,'never'),('voucher_payment','PV-',true,false,6,'never'),('purchase_invoice','PINV-',true,false,6,'never'),('purchase_return','PRT-',true,false,6,'never'),('purchase_order','PO-',true,false,6,'never'),('quotation','QUO-',true,false,6,'never') ON CONFLICT(document_type) DO NOTHING;
CREATE OR REPLACE FUNCTION public.next_document_number(_document_type text,_period_date date DEFAULT current_date,_manual_number text DEFAULT NULL)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE cfg public.document_numbering_settings; scope_key text:='default'; period_part text:=''; next_val bigint; display_no text; uname text; yr text; mo text;
BEGIN
  SELECT * INTO cfg FROM public.document_numbering_settings WHERE document_type=_document_type;
  IF cfg.id IS NULL THEN RAISE EXCEPTION 'إعدادات ترقيم غير موجودة للنوع %',_document_type; END IF;
  IF _manual_number IS NOT NULL AND btrim(_manual_number)<>'' THEN IF NOT cfg.allow_manual_edit THEN RAISE EXCEPTION 'التعديل اليدوي لرقم المستند غير مسموح'; END IF; RETURN btrim(_manual_number); END IF;
  yr:=to_char(coalesce(_period_date,current_date),'YYYY'); mo:=to_char(coalesce(_period_date,current_date),'MM');
  IF cfg.reset_policy='yearly' THEN period_part:=yr; ELSIF cfg.reset_policy='monthly' THEN period_part:=yr||mo; ELSIF cfg.reset_policy='daily' THEN period_part:=to_char(coalesce(_period_date,current_date),'YYYYMMDD'); ELSE period_part:='all'; END IF;
  scope_key:=_document_type||'|'||period_part;
  IF cfg.include_branch AND cfg.branch_label<>'' THEN scope_key:=scope_key||'|b:'||cfg.branch_label; END IF;
  IF cfg.include_user AND auth.uid() IS NOT NULL THEN SELECT username INTO uname FROM public.profiles WHERE id=auth.uid(); scope_key:=scope_key||'|u:'||coalesce(nullif(btrim(uname),''),auth.uid()::text); END IF;
  INSERT INTO public.document_number_sequences(document_type,scope_key,last_value,updated_at) VALUES(_document_type,scope_key,cfg.start_number-1,now()) ON CONFLICT(document_type,scope_key) DO UPDATE SET updated_at=now();
  UPDATE public.document_number_sequences SET last_value=CASE WHEN public.document_number_sequences.last_value<cfg.start_number THEN cfg.start_number ELSE public.document_number_sequences.last_value+1 END,updated_at=now() WHERE document_number_sequences.document_type=_document_type AND document_number_sequences.scope_key=scope_key RETURNING last_value INTO next_val;
  display_no:=cfg.prefix;
  IF cfg.include_branch AND cfg.branch_label<>'' THEN display_no:=display_no||cfg.branch_label||'-'; END IF;
  IF cfg.include_user THEN SELECT username INTO uname FROM public.profiles WHERE id=auth.uid(); display_no:=display_no||coalesce(nullif(btrim(uname),''),'U')||'-'; END IF;
  IF cfg.include_year THEN display_no:=display_no||yr; IF cfg.include_month THEN display_no:=display_no||'-'||mo; END IF; display_no:=display_no||'-'; END IF;
  display_no:=display_no||lpad(next_val::text,greatest(cfg.pad_length,1),'0')||cfg.suffix;
  PERFORM public.log_system_activity('document_number.generated',_document_type,NULL,jsonb_build_object('scope_key',scope_key,'display_number',display_no,'period_date',_period_date));
  RETURN display_no;
END $$;
REVOKE ALL ON FUNCTION public.next_document_number(text,date,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.next_document_number(text,date,text) TO authenticated;
ALTER TABLE public.sales_invoices ADD COLUMN IF NOT EXISTS document_date date NOT NULL DEFAULT current_date,ADD COLUMN IF NOT EXISTS is_backdated boolean NOT NULL DEFAULT false,ADD COLUMN IF NOT EXISTS backdate_reason text,ADD COLUMN IF NOT EXISTS display_number text;
ALTER TABLE public.sales_returns ADD COLUMN IF NOT EXISTS document_date date NOT NULL DEFAULT current_date,ADD COLUMN IF NOT EXISTS is_backdated boolean NOT NULL DEFAULT false,ADD COLUMN IF NOT EXISTS backdate_reason text,ADD COLUMN IF NOT EXISTS display_number text;
ALTER TABLE public.vouchers ADD COLUMN IF NOT EXISTS document_date date NOT NULL DEFAULT current_date,ADD COLUMN IF NOT EXISTS is_backdated boolean NOT NULL DEFAULT false,ADD COLUMN IF NOT EXISTS backdate_reason text,ADD COLUMN IF NOT EXISTS display_number text;
CREATE INDEX IF NOT EXISTS sales_invoices_document_date_idx ON public.sales_invoices(document_date DESC);
CREATE INDEX IF NOT EXISTS sales_returns_document_date_idx ON public.sales_returns(document_date DESC);
CREATE INDEX IF NOT EXISTS vouchers_document_date_idx ON public.vouchers(document_date DESC);