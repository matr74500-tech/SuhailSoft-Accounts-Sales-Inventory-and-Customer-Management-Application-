create table if not exists public.offline_operation_receipts (
  operation_id uuid primary key,
  operation_kind text not null,
  user_id uuid not null,
  created_at timestamptz not null default now()
);
grant select, insert on public.offline_operation_receipts to authenticated;
grant all on public.offline_operation_receipts to service_role;
alter table public.offline_operation_receipts enable row level security;
create policy "users read own receipts" on public.offline_operation_receipts for select to authenticated using (user_id = (select auth.uid()));
create policy "users insert own receipts" on public.offline_operation_receipts for insert to authenticated with check (user_id = (select auth.uid()));

alter table public.purchase_invoices add column if not exists operation_id uuid unique;
create index if not exists purchase_invoices_operation_id_idx on public.purchase_invoices(operation_id);

create or replace function public.post_purchase_offline(
  _operation_id uuid, _supplier text, _warehouse uuid, _items jsonb
) returns uuid language plpgsql security definer set search_path = public as $$
declare invoice_id uuid;
begin
  if exists (select 1 from public.offline_operation_receipts where operation_id = _operation_id) then
    return (select id from public.purchase_invoices where operation_id = _operation_id);
  end if;
  insert into public.offline_operation_receipts (operation_id, operation_kind, user_id)
    values (_operation_id, 'post_purchase', auth.uid());
  invoice_id := public.post_purchase(_supplier, _warehouse, _items);
  update public.purchase_invoices set operation_id=_operation_id where id=invoice_id;
  return invoice_id;
end $$;

revoke execute on function public.post_purchase_offline(uuid, text, uuid, jsonb) from anon, public;
grant execute on function public.post_purchase_offline(uuid, text, uuid, jsonb) to authenticated;
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='offline_operation_receipts') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.offline_operation_receipts;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.save_supplier_offline(
  _operation_id uuid, _id uuid, _name text, _phone text, _address text, _notes text
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE result uuid;
BEGIN
  IF EXISTS (SELECT 1 FROM public.offline_operation_receipts WHERE operation_id=_operation_id) THEN RETURN _id; END IF;
  INSERT INTO public.offline_operation_receipts(operation_id,operation_kind,user_id)
    VALUES(_operation_id,'save_supplier',auth.uid());
  result := public.save_supplier(_id,_name,_phone,_address,_notes);
  RETURN result;
END $$;

CREATE OR REPLACE FUNCTION public.save_product_supplier_offline(
  _operation_id uuid, _product_id uuid, _supplier_id uuid, _supplier_sku text,
  _last_cost numeric, _is_primary boolean
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.offline_operation_receipts WHERE operation_id=_operation_id) THEN RETURN; END IF;
  INSERT INTO public.offline_operation_receipts(operation_id,operation_kind,user_id)
    VALUES(_operation_id,'save_product_supplier',auth.uid());
  PERFORM public.save_product_supplier(_product_id,_supplier_id,_supplier_sku,_last_cost,_is_primary);
END $$;

CREATE OR REPLACE FUNCTION public.save_product_offline(
  _operation_id uuid, _id uuid, _product jsonb, _attributes jsonb, _balances jsonb
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE p public.products%ROWTYPE; item jsonb;
BEGIN
  IF EXISTS (SELECT 1 FROM public.offline_operation_receipts WHERE operation_id=_operation_id) THEN RETURN _id; END IF;
  IF NOT public.employee_can(auth.uid(),'pages','inventory')
    AND NOT public.employee_can(auth.uid(),'pages','prices') THEN RAISE EXCEPTION 'غير مصرح بإدارة الأصناف'; END IF;
  INSERT INTO public.offline_operation_receipts(operation_id,operation_kind,user_id)
    VALUES(_operation_id,'save_product',auth.uid());
  SELECT * INTO p FROM jsonb_populate_record(null::public.products,_product);
  IF _id IS NULL THEN RAISE EXCEPTION 'معرف الصنف مطلوب'; END IF;
  IF EXISTS(SELECT 1 FROM public.products WHERE id=_id) THEN
    IF NOT public.employee_can(auth.uid(),'actions','inventory.edit')
      AND NOT public.employee_can(auth.uid(),'actions','prices.update') THEN RAISE EXCEPTION 'غير مصرح بتعديل الصنف'; END IF;
  ELSE
    IF NOT public.employee_can(auth.uid(),'pages','inventory')
      OR NOT public.employee_can(auth.uid(),'actions','inventory.create') THEN RAISE EXCEPTION 'غير مصرح بإضافة صنف'; END IF;
    INSERT INTO public.products(id,name) VALUES(_id,p.name);
  END IF;
  UPDATE public.products SET
    name=CASE WHEN _product?'name' THEN p.name ELSE name END,
    description=CASE WHEN _product?'description' THEN p.description ELSE description END,
    model_no=CASE WHEN _product?'model_no' THEN p.model_no ELSE model_no END,
    barcode=CASE WHEN _product?'barcode' THEN p.barcode ELSE barcode END,
    category_id=CASE WHEN _product?'category_id' THEN p.category_id ELSE category_id END,
    warehouse_id=CASE WHEN _product?'warehouse_id' THEN p.warehouse_id ELSE warehouse_id END,
    shelf=CASE WHEN _product?'shelf' THEN p.shelf ELSE shelf END,
    unit=CASE WHEN _product?'unit' THEN p.unit ELSE unit END,
    major_unit=CASE WHEN _product?'major_unit' THEN p.major_unit ELSE major_unit END,
    pack_capacity=CASE WHEN _product?'pack_capacity' THEN p.pack_capacity ELSE pack_capacity END,
    cost=CASE WHEN _product?'cost' THEN p.cost ELSE cost END,
    price=CASE WHEN _product?'price' THEN p.price ELSE price END,
    price_special=CASE WHEN _product?'price_special' THEN p.price_special ELSE price_special END,
    price_half=CASE WHEN _product?'price_half' THEN p.price_half ELSE price_half END,
    price_wholesale=CASE WHEN _product?'price_wholesale' THEN p.price_wholesale ELSE price_wholesale END,
    price_bulk=CASE WHEN _product?'price_bulk' THEN p.price_bulk ELSE price_bulk END,
    reorder_level=CASE WHEN _product?'reorder_level' THEN p.reorder_level ELSE reorder_level END,
    reorder_qty=CASE WHEN _product?'reorder_qty' THEN p.reorder_qty ELSE reorder_qty END,
    expiry_date=CASE WHEN _product?'expiry_date' THEN p.expiry_date ELSE expiry_date END,
    supplier=CASE WHEN _product?'supplier' THEN p.supplier ELSE supplier END,
    updated_at=now() WHERE id=_id;
  IF _attributes IS NOT NULL AND _attributes <> '{}'::jsonb THEN PERFORM public.save_product_attributes(_id,_attributes); END IF;
  IF _balances IS NOT NULL AND jsonb_array_length(_balances)>0 THEN PERFORM public.set_initial_stocks(_id,_balances); END IF;
  RETURN _id;
END $$;

REVOKE ALL ON FUNCTION public.save_supplier_offline(uuid,uuid,text,text,text,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.save_product_supplier_offline(uuid,uuid,uuid,text,numeric,boolean) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.save_product_offline(uuid,uuid,jsonb,jsonb,jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_supplier_offline(uuid,uuid,text,text,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_product_supplier_offline(uuid,uuid,uuid,text,numeric,boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_product_offline(uuid,uuid,jsonb,jsonb,jsonb) TO authenticated;

CREATE OR REPLACE FUNCTION public.save_catalog_setting_offline(
  _operation_id uuid, _table text, _id uuid, _record jsonb
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE r jsonb := _record;
BEGIN
  IF EXISTS (SELECT 1 FROM public.offline_operation_receipts WHERE operation_id=_operation_id) THEN RETURN _id; END IF;
  IF NOT public.employee_can(auth.uid(),'pages','settings')
    OR NOT public.employee_can(auth.uid(),'actions','settings.manage') THEN RAISE EXCEPTION 'غير مصرح بإدارة الإعدادات'; END IF;
  IF _table='categories' THEN
    IF EXISTS(SELECT 1 FROM public.categories WHERE id=_id) THEN
      UPDATE public.categories SET name=coalesce(r->>'name',name),prefix=coalesce(r->>'prefix',prefix) WHERE id=_id;
    ELSE INSERT INTO public.categories(id,name,prefix) VALUES(_id,r->>'name',coalesce(r->>'prefix','ITM')); END IF;
  ELSIF _table='warehouses' THEN
    IF EXISTS(SELECT 1 FROM public.warehouses WHERE id=_id) THEN
      UPDATE public.warehouses SET name=coalesce(r->>'name',name) WHERE id=_id;
    ELSE INSERT INTO public.warehouses(id,name) VALUES(_id,r->>'name'); END IF;
  ELSIF _table='units' THEN
    IF EXISTS(SELECT 1 FROM public.units WHERE id=_id) THEN
      UPDATE public.units SET name=coalesce(r->>'name',name),factor=coalesce((r->>'factor')::numeric,factor) WHERE id=_id;
    ELSE INSERT INTO public.units(id,name,factor) VALUES(_id,r->>'name',coalesce((r->>'factor')::numeric,1)); END IF;
  ELSIF _table='custom_fields' THEN
    IF EXISTS(SELECT 1 FROM public.custom_fields WHERE id=_id) THEN
      UPDATE public.custom_fields SET name=coalesce(r->>'name',name),kind=coalesce(r->>'kind',kind),
        options=CASE WHEN r?'options' THEN ARRAY(SELECT jsonb_array_elements_text(r->'options')) ELSE options END WHERE id=_id;
    ELSE INSERT INTO public.custom_fields(id,name,kind,options)
      VALUES(_id,r->>'name',coalesce(r->>'kind','text'),coalesce(ARRAY(SELECT jsonb_array_elements_text(r->'options')),ARRAY[]::text[]));
    END IF;
  ELSE RAISE EXCEPTION 'نوع إعداد غير مدعوم';
  END IF;
  INSERT INTO public.offline_operation_receipts(operation_id,operation_kind,user_id)
    VALUES(_operation_id,'save_catalog_setting',auth.uid());
  RETURN _id;
END $$;

CREATE OR REPLACE FUNCTION public.upload_product_image_offline(
  _operation_id uuid, _product_id uuid, _image_data_url text
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.offline_operation_receipts WHERE operation_id=_operation_id) THEN RETURN; END IF;
  IF NOT public.employee_can(auth.uid(),'pages','inventory')
    AND NOT public.employee_can(auth.uid(),'pages','prices') THEN RAISE EXCEPTION 'غير مصرح بتعديل الصور'; END IF;
  INSERT INTO public.offline_operation_receipts(operation_id,operation_kind,user_id)
    VALUES(_operation_id,'upload_product_image',auth.uid());
  UPDATE public.products SET image_url=_image_data_url, updated_at=now() WHERE id=_product_id;
END $$;

REVOKE ALL ON FUNCTION public.save_catalog_setting_offline(uuid,text,uuid,jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_catalog_setting_offline(uuid,text,uuid,jsonb) TO authenticated;
REVOKE ALL ON FUNCTION public.upload_product_image_offline(uuid,uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.upload_product_image_offline(uuid,uuid,text) TO authenticated;

CREATE INDEX IF NOT EXISTS purchase_order_items_order_id_idx ON public.purchase_order_items (order_id);
CREATE INDEX IF NOT EXISTS purchase_order_items_product_id_idx ON public.purchase_order_items (product_id);
CREATE INDEX IF NOT EXISTS product_suppliers_supplier_id_idx ON public.product_suppliers (supplier_id);
CREATE INDEX IF NOT EXISTS shelf_stock_warehouse_id_idx ON public.shelf_stock (warehouse_id);
CREATE INDEX IF NOT EXISTS stock_movements_product_id_warehouse_id_idx ON public.stock_movements (product_id, warehouse_id);
CREATE INDEX IF NOT EXISTS stock_movements_created_at_idx ON public.stock_movements (created_at DESC);
CREATE INDEX IF NOT EXISTS sales_items_product_id_idx ON public.sales_items (product_id);
CREATE INDEX IF NOT EXISTS cash_transactions_source_idx ON public.cash_transactions (source_type, source_id);
CREATE INDEX IF NOT EXISTS vouchers_customer_id_idx ON public.vouchers (customer_id);
CREATE INDEX IF NOT EXISTS customers_phone_idx ON public.customers (phone);
CREATE INDEX IF NOT EXISTS products_category_id_idx ON public.products (category_id);
CREATE INDEX IF NOT EXISTS products_warehouse_id_idx ON public.products (warehouse_id);
CREATE INDEX IF NOT EXISTS reorder_requests_product_id_idx ON public.reorder_requests (product_id);
CREATE INDEX IF NOT EXISTS reorder_requests_warehouse_id_idx ON public.reorder_requests (warehouse_id);
CREATE INDEX IF NOT EXISTS stock_warehouse_id_idx ON public.stock (warehouse_id);
CREATE INDEX IF NOT EXISTS stock_minimums_warehouse_id_idx ON public.stock_minimums (warehouse_id);
CREATE INDEX IF NOT EXISTS purchase_invoices_warehouse_id_idx ON public.purchase_invoices (warehouse_id);
CREATE INDEX IF NOT EXISTS purchase_items_invoice_id_idx ON public.purchase_items (invoice_id);
CREATE INDEX IF NOT EXISTS purchase_items_product_id_idx ON public.purchase_items (product_id);
CREATE INDEX IF NOT EXISTS purchase_orders_supplier_id_idx ON public.purchase_orders (supplier_id);
CREATE INDEX IF NOT EXISTS purchase_orders_warehouse_id_idx ON public.purchase_orders (warehouse_id);
CREATE INDEX IF NOT EXISTS purchase_orders_purchase_invoice_id_idx ON public.purchase_orders (purchase_invoice_id);
CREATE INDEX IF NOT EXISTS sales_invoices_warehouse_id_idx ON public.sales_invoices (warehouse_id);
CREATE INDEX IF NOT EXISTS sales_invoices_currency_code_idx ON public.sales_invoices (currency_code);
CREATE INDEX IF NOT EXISTS cash_transactions_currency_code_idx ON public.cash_transactions (currency_code);
CREATE INDEX IF NOT EXISTS daily_cash_closings_currency_code_idx ON public.daily_cash_closings (currency_code);
CREATE INDEX IF NOT EXISTS customer_payment_plans_customer_id_idx ON public.customer_payment_plans (customer_id);

DO $$ BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'stock_movements_kind_check'
    AND conrelid = 'public.stock_movements'::regclass
  ) THEN
    ALTER TABLE public.stock_movements ADD CONSTRAINT stock_movements_kind_check
    CHECK (kind IN ('count','purchase','sale','transfer_in','transfer_out','restock','adjustment','shelf_in','shelf_out'));
  END IF;
END $$;

ALTER TABLE public.app_settings
ADD COLUMN IF NOT EXISTS payment_methods jsonb NOT NULL DEFAULT '["نقدي YER", "سعودي SAR", "تحويلات شبكات محلية", "آجل"]'::jsonb;

DROP POLICY IF EXISTS "managers manage warehouses" ON public.warehouses;
CREATE POLICY "managers manage warehouses" ON public.warehouses FOR ALL TO authenticated
  USING (
    (select public.has_role((select auth.uid()),'admin')) OR
    (select public.has_role((select auth.uid()),'storekeeper')) OR
    (public.employee_can(auth.uid(),'pages','settings') AND public.employee_can(auth.uid(),'actions','settings.manage'))
  )
  WITH CHECK (
    (select public.has_role((select auth.uid()),'admin')) OR
    (select public.has_role((select auth.uid()),'storekeeper')) OR
    (public.employee_can(auth.uid(),'pages','settings') AND public.employee_can(auth.uid(),'actions','settings.manage'))
  );

CREATE TABLE IF NOT EXISTS public.product_units (
  product_id uuid NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  unit_name text NOT NULL,
  factor numeric NOT NULL DEFAULT 1 CHECK (factor > 0),
  is_base boolean NOT NULL DEFAULT false,
  sort_order integer NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (product_id, unit_name)
);
GRANT SELECT ON public.product_units TO authenticated;
GRANT ALL ON public.product_units TO service_role;
ALTER TABLE public.product_units ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read product units" ON public.product_units FOR SELECT TO authenticated
  USING (public.employee_can(auth.uid(),'fields','unit'));
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='product_units'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.product_units;
  END IF;
END $$;

ALTER TABLE public.product_suppliers ADD COLUMN IF NOT EXISTS priority integer NOT NULL DEFAULT 0;

CREATE OR REPLACE FUNCTION public.save_product_units(_product uuid, _units jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE item jsonb; uname text; ufactor numeric; uisbase boolean; uorder int;
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','inventory')
     OR NOT public.employee_can(auth.uid(),'fields','unit') THEN
    RAISE EXCEPTION 'غير مصرح بتعديل وحدات الصنف';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.products WHERE id=_product) THEN
    RAISE EXCEPTION 'الصنف غير موجود';
  END IF;
  DELETE FROM public.product_units WHERE product_id=_product;
  IF _units IS NOT NULL AND jsonb_typeof(_units)='array' THEN
    FOR item IN SELECT value FROM jsonb_array_elements(_units) LOOP
      uname := nullif(btrim(item->>'unit_name'),'');
      ufactor := coalesce((item->>'factor')::numeric,1);
      uisbase := coalesce((item->>'is_base')::boolean,false);
      uorder := coalesce((item->>'sort_order')::int,0);
      IF uname IS NULL OR ufactor IS NULL OR ufactor <= 0 THEN
        RAISE EXCEPTION 'اسم الوحدة أو معامل التحويل غير صالح';
      END IF;
      INSERT INTO public.product_units(product_id,unit_name,factor,is_base,sort_order)
      VALUES(_product,uname,ufactor,uisbase,uorder);
    END LOOP;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.save_product_units_offline(_operation_id uuid, _product uuid, _units jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.offline_operation_receipts WHERE operation_id=_operation_id) THEN RETURN; END IF;
  INSERT INTO public.offline_operation_receipts(operation_id,operation_kind,user_id)
    VALUES(_operation_id,'save_product_units',auth.uid());
  PERFORM public.save_product_units(_product,_units);
END $$;

REVOKE ALL ON FUNCTION public.save_product_units(uuid,jsonb) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.save_product_units_offline(uuid,uuid,jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_product_units(uuid,jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_product_units_offline(uuid,uuid,jsonb) TO authenticated;

CREATE OR REPLACE FUNCTION public.save_product_opening_balances(_product uuid, _balances jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE item jsonb; wh uuid; qty numeric; shelf text;
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','inventory')
     OR NOT public.employee_can(auth.uid(),'actions','stocktake.adjust')
     OR NOT public.employee_can(auth.uid(),'fields','quantity') THEN
    RAISE EXCEPTION 'غير مصرح بإدخال الأرصدة الافتتاحية';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.products WHERE id=_product)
     OR jsonb_typeof(_balances) <> 'array' THEN
    RAISE EXCEPTION 'بيانات الأرصدة الافتتاحية غير صالحة';
  END IF;
  FOR item IN SELECT value FROM jsonb_array_elements(_balances) LOOP
    wh := (item->>'warehouse_id')::uuid;
    qty := (item->>'quantity')::numeric;
    shelf := nullif(btrim(coalesce(item->>'shelf','')),'');
    IF wh IS NULL OR qty IS NULL OR qty < 0
       OR NOT EXISTS (SELECT 1 FROM public.warehouses WHERE id=wh) THEN
      RAISE EXCEPTION 'المستودع أو الكمية غير صالح';
    END IF;
    IF qty > 0 THEN
      PERFORM public.set_stock(_product,wh,qty,'رصيد افتتاحي');
      IF shelf IS NOT NULL THEN
        INSERT INTO public.shelf_stock(product_id,warehouse_id,shelf,quantity)
        VALUES(_product,wh,shelf,qty)
        ON CONFLICT (product_id,warehouse_id,shelf)
        DO UPDATE SET quantity=excluded.quantity, updated_at=now();
      END IF;
    END IF;
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION public.save_product_opening_balances_offline(_operation_id uuid, _product uuid, _balances jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.offline_operation_receipts WHERE operation_id=_operation_id) THEN RETURN; END IF;
  INSERT INTO public.offline_operation_receipts(operation_id,operation_kind,user_id)
    VALUES(_operation_id,'save_product_opening_balances',auth.uid());
  PERFORM public.save_product_opening_balances(_product,_balances);
END $$;

CREATE OR REPLACE FUNCTION public.save_product_suppliers(_product uuid, _items jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE item jsonb; sid uuid; psku text; pcost numeric; idx int := 0;
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','suppliers')
     OR NOT public.employee_can(auth.uid(),'actions','suppliers.manage') THEN
    RAISE EXCEPTION 'غير مصرح بربط الموردين بالصنف';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.products WHERE id=_product) THEN
    RAISE EXCEPTION 'الصنف غير موجود';
  END IF;
  DELETE FROM public.product_suppliers WHERE product_id=_product;
  IF _items IS NOT NULL AND jsonb_typeof(_items)='array' THEN
    FOR item IN SELECT value FROM jsonb_array_elements(_items) LOOP
      sid := (item->>'supplier_id')::uuid;
      psku := nullif(btrim(coalesce(item->>'supplier_sku','')),'');
      pcost := coalesce((item->>'last_cost')::numeric,0);
      IF sid IS NULL OR pcost IS NULL OR pcost < 0
         OR NOT EXISTS (SELECT 1 FROM public.suppliers WHERE id=sid AND active) THEN
        RAISE EXCEPTION 'بيانات ربط المورد غير صالحة';
      END IF;
      INSERT INTO public.product_suppliers(product_id,supplier_id,supplier_sku,last_cost,is_primary,priority)
      VALUES(_product,sid,psku,pcost,(idx = 0),idx);
      idx := idx + 1;
    END LOOP;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.save_product_suppliers_offline(_operation_id uuid, _product uuid, _items jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.offline_operation_receipts WHERE operation_id=_operation_id) THEN RETURN; END IF;
  INSERT INTO public.offline_operation_receipts(operation_id,operation_kind,user_id)
    VALUES(_operation_id,'save_product_suppliers',auth.uid());
  PERFORM public.save_product_suppliers(_product,_items);
END $$;

REVOKE ALL ON FUNCTION public.save_product_opening_balances(uuid,jsonb) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.save_product_opening_balances_offline(uuid,uuid,jsonb) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.save_product_suppliers(uuid,jsonb) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.save_product_suppliers_offline(uuid,uuid,jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_product_opening_balances(uuid,jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_product_opening_balances_offline(uuid,uuid,jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_product_suppliers(uuid,jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.save_product_suppliers_offline(uuid,uuid,jsonb) TO authenticated;