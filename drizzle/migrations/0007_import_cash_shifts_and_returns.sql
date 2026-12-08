CREATE TABLE IF NOT EXISTS public.cash_shifts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  opened_by uuid,
  closed_by uuid,
  opened_at timestamptz NOT NULL DEFAULT now(),
  closed_at timestamptz,
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open','closed')),
  opening jsonb NOT NULL DEFAULT '{}'::jsonb,
  counted jsonb,
  expected jsonb,
  difference jsonb,
  notes text,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS cash_shifts_single_open ON public.cash_shifts ((1)) WHERE status = 'open';
GRANT SELECT ON public.cash_shifts TO authenticated;
GRANT ALL ON public.cash_shifts TO service_role;
ALTER TABLE public.cash_shifts ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read cash shifts" ON public.cash_shifts FOR SELECT TO authenticated
  USING (public.employee_can(auth.uid(),'pages','cash') OR public.employee_can(auth.uid(),'pages','reports'));
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='cash_shifts'
  ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.cash_shifts;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.open_cash_shift(_opening jsonb DEFAULT '{}'::jsonb)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE shift_id uuid; item record; amt numeric;
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','cash')
     OR NOT public.employee_can(auth.uid(),'actions','cash.manage') THEN
    RAISE EXCEPTION 'غير مصرح بإدارة الورديات';
  END IF;
  IF EXISTS (SELECT 1 FROM public.cash_shifts WHERE status='open') THEN
    RAISE EXCEPTION 'توجد وردية مفتوحة بالفعل';
  END IF;
  IF _opening IS NOT NULL AND jsonb_typeof(_opening) <> 'object' THEN
    RAISE EXCEPTION 'بيانات الرصيد الافتتاحي غير صالحة';
  END IF;
  IF _opening IS NOT NULL AND jsonb_typeof(_opening)='object' THEN
    FOR item IN SELECT key AS k, value AS v FROM jsonb_object_each(_opening) LOOP
      amt := (item.v #>> '{}')::numeric;
      IF amt IS NULL OR amt < 0 THEN
        RAISE EXCEPTION 'قيمة رصيد افتتاحي غير صالحة للعملة %', item.k;
      END IF;
      IF NOT EXISTS (SELECT 1 FROM public.currencies WHERE currencies.code = item.k AND active) THEN
        RAISE EXCEPTION 'العملة غير موجودة أو غير نشطة: %', item.k;
      END IF;
    END LOOP;
  END IF;
  INSERT INTO public.cash_shifts(opened_by, opening, status)
    VALUES(auth.uid(), coalesce(_opening,'{}'::jsonb), 'open')
    RETURNING id INTO shift_id;
  RETURN shift_id;
END $$;

CREATE OR REPLACE FUNCTION public.close_cash_shift(_id uuid, _counts jsonb, _notes text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE sh public.cash_shifts; item record; code text; opening numeric; counted numeric;
  expected numeric; difference numeric; cnt_json jsonb := '{}'::jsonb;
  exp_json jsonb := '{}'::jsonb; diff_json jsonb := '{}'::jsonb;
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','cash')
     OR NOT public.employee_can(auth.uid(),'actions','cash.close') THEN
    RAISE EXCEPTION 'غير مصرح بإقفال الوردية';
  END IF;
  SELECT * INTO sh FROM public.cash_shifts WHERE id=_id FOR UPDATE;
  IF sh.id IS NULL OR sh.status <> 'open' THEN
    RAISE EXCEPTION 'الوردية غير موجودة أو مغلقة بالفعل';
  END IF;
  IF _counts IS NULL OR jsonb_typeof(_counts) <> 'object' THEN
    RAISE EXCEPTION 'بيانات العد الفعلي غير صالحة';
  END IF;
  FOR item IN SELECT key AS k, value AS v FROM jsonb_object_each(_counts) LOOP
    code := item.k;
    counted := (item.v #>> '{}')::numeric;
    IF counted IS NULL OR counted < 0 THEN
      RAISE EXCEPTION 'قيمة عد غير صالحة للعملة %', code;
    END IF;
    opening := coalesce((sh.opening->>code)::numeric, 0);
    SELECT opening + coalesce(sum(ct.amount),0) INTO expected
      FROM public.cash_transactions ct
      WHERE ct.affects_drawer AND ct.currency_code = code
        AND ct.created_at >= sh.opened_at AND ct.created_at <= now();
    difference := counted - expected;
    cnt_json := cnt_json || jsonb_build_object(code, counted);
    exp_json := exp_json || jsonb_build_object(code, expected);
    diff_json := diff_json || jsonb_build_object(code, difference);
  END LOOP;
  UPDATE public.cash_shifts SET status='closed', closed_at=now(), closed_by=auth.uid(),
    counted=cnt_json, expected=exp_json, difference=diff_json,
    notes=coalesce(_notes, notes)
    WHERE id=_id;
END $$;

REVOKE ALL ON FUNCTION public.open_cash_shift(jsonb) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.close_cash_shift(uuid,jsonb,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.open_cash_shift(jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.close_cash_shift(uuid,jsonb,text) TO authenticated;

ALTER TABLE public.stock_movements DROP CONSTRAINT IF EXISTS stock_movements_kind_check;
ALTER TABLE public.stock_movements ADD CONSTRAINT stock_movements_kind_check
  CHECK (kind IN ('count','purchase','sale','transfer_in','transfer_out','restock','adjustment','shelf_in','shelf_out','return_in','return_out'));
ALTER TABLE public.cash_transactions DROP CONSTRAINT IF EXISTS cash_transactions_source_type_check;
ALTER TABLE public.cash_transactions ADD CONSTRAINT cash_transactions_source_type_check
  CHECK (source_type IN ('sale','voucher','return'));

CREATE TABLE IF NOT EXISTS public.sales_returns (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  number bigint GENERATED BY DEFAULT AS IDENTITY UNIQUE,
  operation_id uuid NOT NULL UNIQUE,
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','posted','cancelled')),
  invoice_id uuid REFERENCES public.sales_invoices(id) ON DELETE SET NULL,
  customer_id uuid REFERENCES public.customers(id) ON DELETE SET NULL,
  customer_name text,
  warehouse_id uuid NOT NULL REFERENCES public.warehouses(id),
  currency_code text NOT NULL REFERENCES public.currencies(code),
  exchange_rate_to_yer numeric NOT NULL CHECK (exchange_rate_to_yer > 0),
  refund_kind text NOT NULL DEFAULT 'credit' CHECK (refund_kind IN ('cash','credit')),
  payment_method text NOT NULL DEFAULT 'نقدي',
  affects_drawer boolean NOT NULL DEFAULT false,
  subtotal_yer numeric NOT NULL DEFAULT 0 CHECK (subtotal_yer >= 0),
  total_yer numeric NOT NULL DEFAULT 0 CHECK (total_yer >= 0),
  notes text,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  posted_at timestamptz
);
CREATE INDEX IF NOT EXISTS sales_returns_posted_date ON public.sales_returns (posted_at DESC) WHERE status = 'posted';
CREATE INDEX IF NOT EXISTS sales_returns_invoice ON public.sales_returns (invoice_id);
CREATE INDEX IF NOT EXISTS sales_returns_customer ON public.sales_returns (customer_id, posted_at DESC);

CREATE TABLE IF NOT EXISTS public.sales_return_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  return_id uuid NOT NULL REFERENCES public.sales_returns(id) ON DELETE CASCADE,
  product_id uuid NOT NULL REFERENCES public.products(id) ON DELETE RESTRICT,
  quantity numeric NOT NULL CHECK (quantity > 0),
  unit_price_yer numeric NOT NULL CHECK (unit_price_yer >= 0),
  condition text NOT NULL DEFAULT 'intact' CHECK (condition IN ('intact','damaged','other')),
  disposition text NOT NULL DEFAULT 'restock' CHECK (disposition IN ('restock','scrap','supplier_return')),
  total_yer numeric NOT NULL CHECK (total_yer >= 0)
);
CREATE INDEX IF NOT EXISTS sales_return_items_return ON public.sales_return_items (return_id);
CREATE INDEX IF NOT EXISTS sales_return_items_product ON public.sales_return_items (product_id);

CREATE TABLE IF NOT EXISTS public.supplier_returns (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  number bigint GENERATED BY DEFAULT AS IDENTITY UNIQUE,
  supplier_id uuid NOT NULL REFERENCES public.suppliers(id),
  warehouse_id uuid NOT NULL REFERENCES public.warehouses(id),
  status text NOT NULL DEFAULT 'posted' CHECK (status IN ('posted','cancelled')),
  total_cost numeric NOT NULL DEFAULT 0 CHECK (total_cost >= 0),
  notes text,
  return_id uuid REFERENCES public.sales_returns(id) ON DELETE SET NULL,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS supplier_returns_supplier ON public.supplier_returns (supplier_id);
CREATE INDEX IF NOT EXISTS supplier_returns_return ON public.supplier_returns (return_id);

CREATE TABLE IF NOT EXISTS public.supplier_return_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  supplier_return_id uuid NOT NULL REFERENCES public.supplier_returns(id) ON DELETE CASCADE,
  product_id uuid NOT NULL REFERENCES public.products(id) ON DELETE RESTRICT,
  quantity numeric NOT NULL CHECK (quantity > 0),
  unit_cost numeric NOT NULL CHECK (unit_cost >= 0)
);
CREATE INDEX IF NOT EXISTS supplier_return_items_sr ON public.supplier_return_items (supplier_return_id);

GRANT SELECT ON public.sales_returns, public.sales_return_items, public.supplier_returns, public.supplier_return_items TO authenticated;
GRANT ALL ON public.sales_returns, public.sales_return_items, public.supplier_returns, public.supplier_return_items TO service_role;
ALTER TABLE public.sales_returns ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sales_return_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.supplier_returns ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.supplier_return_items ENABLE ROW LEVEL SECURITY;

CREATE POLICY "read sales returns" ON public.sales_returns FOR SELECT TO authenticated
  USING (public.employee_can(auth.uid(),'pages','returns') OR public.employee_can(auth.uid(),'pages','sales') OR public.employee_can(auth.uid(),'pages','alerts') OR public.employee_can(auth.uid(),'pages','reports'));
CREATE POLICY "read sales return items" ON public.sales_return_items FOR SELECT TO authenticated
  USING (public.employee_can(auth.uid(),'pages','returns') OR public.employee_can(auth.uid(),'pages','sales') OR public.employee_can(auth.uid(),'pages','alerts') OR public.employee_can(auth.uid(),'pages','reports'));
CREATE POLICY "read supplier returns" ON public.supplier_returns FOR SELECT TO authenticated
  USING (public.employee_can(auth.uid(),'pages','returns') OR public.employee_can(auth.uid(),'pages','purchases') OR public.employee_can(auth.uid(),'pages','suppliers') OR public.employee_can(auth.uid(),'pages','reports'));
CREATE POLICY "read supplier return items" ON public.supplier_return_items FOR SELECT TO authenticated
  USING (public.employee_can(auth.uid(),'pages','returns') OR public.employee_can(auth.uid(),'pages','purchases') OR public.employee_can(auth.uid(),'pages','suppliers') OR public.employee_can(auth.uid(),'pages','reports'));
CREATE POLICY "read suppliers for returns" ON public.suppliers FOR SELECT TO authenticated
  USING (public.employee_can(auth.uid(),'pages','returns'));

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
      THEN ARRAY['dashboard','inventory','purchases','prices','alerts','labels','catalog','stocktake','transfers','reorders','settings','sales','customers','cash','reports','suppliers','purchase_orders','returns']
      ELSE ARRAY['dashboard','inventory','alerts','labels','catalog','sales','customers','cash','returns']
    END);
  END IF;
  IF _kind = 'actions' THEN
    RETURN _key = ANY(CASE WHEN manager
      THEN ARRAY['inventory.create','inventory.edit','inventory.import','inventory.export','prices.update','purchases.post','stocktake.adjust','transfers.post','reorders.receive','settings.manage','catalog.print','labels.print','sales.draft','sales.post','sales.override_price','customers.manage','cash.manage','cash.close','reports.view','suppliers.manage','purchase_orders.manage','returns.manage']
      ELSE ARRAY['inventory.export','catalog.print','labels.print','sales.draft','sales.post','customers.manage','cash.manage','returns.manage']
    END);
  END IF;
  RETURN false;
END $$;

CREATE OR REPLACE FUNCTION public.post_return(
  _operation_id uuid, _invoice_id uuid, _customer_id uuid, _customer_name text,
  _warehouse uuid, _currency_code text, _rate_to_yer numeric, _refund_kind text,
  _payment_method text, _notes text, _items jsonb
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  line jsonb; v_total numeric := 0; v_affects boolean; sr_id uuid; sup record;
  v_return_id uuid; v_product uuid; v_qty numeric; v_price numeric;
  v_condition text; v_disposition text; v_sold numeric; v_returned numeric;
BEGIN
  SELECT id INTO v_return_id FROM public.sales_returns WHERE operation_id = _operation_id;
  IF v_return_id IS NOT NULL THEN RETURN v_return_id; END IF;
  IF NOT public.employee_can(auth.uid(),'pages','returns')
    OR NOT public.employee_can(auth.uid(),'actions','returns.manage')
    OR NOT public.employee_can(auth.uid(),'fields','quantity') THEN
    RAISE EXCEPTION 'غير مصرح باعتماد المرتجعات';
  END IF;
  IF _warehouse IS NULL OR _rate_to_yer IS NULL OR _rate_to_yer <= 0
    OR _refund_kind NOT IN ('cash','credit')
    OR jsonb_typeof(_items) <> 'array' OR jsonb_array_length(_items) = 0 THEN
    RAISE EXCEPTION 'بيانات المرتجع غير صالحة';
  END IF;
  IF NOT EXISTS (SELECT 一根1 FROM public.warehouses WHERE id=_warehouse) THEN RAISE EXCEPTION 'المستودع غير موجود'; END IF;
  IF _customer_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.customers WHERE id=_customer_id AND active) THEN
    RAISE EXCEPTION 'العميل غير موجود أو غير نشط';
  END IF;
  IF _refund_kind = 'credit' AND _customer_id IS NULL THEN RAISE EXCEPTION 'اختر عميلاً لرد القيمة إلى الحساب'; END IF;
  v_affects := (_refund_kind = 'cash');
  IF v_affects AND EXISTS (
    SELECT 1 FROM public.daily_cash_closings WHERE business_date = current_date AND currency_code = _currency_code
  ) THEN RAISE EXCEPTION 'تم إقفال الصندوق لهذه العملة اليوم'; END IF;
  INSERT INTO public.sales_returns (status, operation_id, invoice_id, customer_id, customer_name,
    warehouse_id, currency_code, exchange_rate_to_yer, refund_kind, payment_method, affects_drawer, notes, created_by)
  VALUES ('draft', _operation_id, _invoice_id, _customer_id, nullif(btrim(_customer_name),''), _warehouse,
    _currency_code, _rate_to_yer, _refund_kind俄罗斯, coalesce(nullif(btrim(_payment_method),''),'نقدي'),
    v_affects, nullif(btrim(_notes),''), auth.uid())
  RETURNING id INTO v_return_id;
  FOR line IN SELECT value FROM jsonb_array_elements(_items) LOOP
    v_product := (line->>'product_id')::uuid;
    v_qty := (line->>'quantity')::numeric;
    v_price := (line->>'unit_price_yer')::numeric;
    v_condition := coalesce(line->>'condition','intact');
    v_disposition := coalesce(line->'disposition','restock');
    IF v_qty IS NULL OR v_qty <= 0 OR v_price IS NULL OR v_price < 0
      OR v_condition NOT IN ('intact','damaged','other')
      OR v_disposition NOT IN ('restock','scrap','supplier_return') THEN
      RAISE EXCEPTION 'بيانات صنف غير صالحة في المرتجع';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.products WHERE id=v_product) THEN RAISE EXCEPTION 'الصنف غير موجود'; END IF;
    IF _invoice_id IS NOT NULL THEN
      SELECT coalesce(sum(quantity),0) INTO v_sold FROM public.sales_items
        WHERE invoice_id=_invoice_id AND product_id=v_product;
      SELECT coalesce(sum(ri.quantity),0) INTO v_returned
        FROM public.sales_return_items ri
        JOIN public.sales_returns r2 ON r2.id=ri.return_id
        WHERE r2.invoice_id=_invoice_id AND r2.status='posted' AND ri.product_id=v_product;
      IF v_returned + v_qty > v_sold THEN
        RAISE EXCEPTION 'كمية المرتجع للصنف % تتجاوز الكمية المبيعة', v_product;
      END IF;
    END IF;
    INSERT INTO public.sales_return_items (return_id, product_id, quantity, unit_price_yer, condition, disposition, total_yer)
      VALUES (v_return_id, v_product, v_qty, v_price, v_condition, v_disposition, v_qty*v_price);
    v_total := v_total + v_qty*v_price;
    INSERT INTO public.stock (product_id, warehouse_id, quantity, updated_at)
      VALUES (v_product, _warehouse, v_qty, now())
      ON CONFLICT (product_id, warehouse_id) DO UPDATE
        SET quantity = public.stock.quantity + excluded.quantity, updated_at = now();
    INSERT INTO public.stock_movements (product_id, warehouse_id, kind, quantity, user_id, note)
      VALUES (v_product, _warehouse, 'return_in', v_qty, auth.uid(), 'مرتجع');
    IF v_disposition = 'scrap' THEN
      UPDATE public.stock SET quantity = quantity - v_qty, updated_at = now()
        WHERE product_id=v_product AND warehouse_id=_warehouse;
      INSERT INTO public.stock_movements (product_id, warehouse_id, kind, quantity, user_id, note)
        VALUES (v_product, _warehouse, 'return_out', -v_qty, auth.uid(), 'إتلاف مرتجع');
    ELSIF v_disposition = 'supplier_return' THEN
      UPDATE public.stock SET quantity = quantity - v_qty, updated_at = now()
        WHERE product_id=v_product AND warehouse_id=_warehouse;
      INSERT INTO public.stock_movements (product_id, warehouse_id, kind, quantity, user_id, note)
        VALUES (v_product, _warehouse, 'return_out', -v_qty, auth.uid(), 'إرجاع للمورد');
    END IF;
  END LOOP;
  UPDATE public.sales_returns SET status='posted', posted_at=now(), subtotal_yer=v_total, total_yer=v_total
    WHERE id=v_return_id;
  FOR sup IN
    SELECT DISTINCT ps.supplier_id
    FROM public.sales_return_items ri
    JOIN public.product_suppliers ps ON ps.product_id = ri.product_id AND ps.is_primary
    JOIN public.suppliers s ON s.id = ps.supplier_id AND s.active
    WHERE ri.return_id = v_return_id AND ri.disposition = 'supplier_return'
  LOOP
    INSERT INTO public.supplier_returns (supplier_id, warehouse_id, status, notes, return_id, created_by)
      VALUES (sup.supplier_id, _warehouse, 'posted', 'مرتجع من العميل', v_return_id, auth.uid())
      RETURNING id INTO sr_id;
    INSERT INTO public.supplier_return_items (supplier_return_id, product_id, quantity, unit_cost)
      SELECT sr_id, ri.product_id, ri.quantity, coalesce(p.cost,0)
      FROM public.sales_return_items ri
      JOIN public.products p ON p.id = ri.product_id
      JOIN public.product_suppliers ps ON ps.product_id = ri.product_id AND ps.is_primary
      WHERE ri.return_id = v_return_id AND ri.disposition = 'supplier_return'
        AND ps.supplier_id = sup.supplier_id;
    UPDATE public.supplier_returns SET total_cost =
      (SELECT coalesce(sum(quantity*unit_cost),0) FROM public.supplier_return_items WHERE supplier_return_id = sr_id)
      WHERE id = sr_id;
  END LOOP;
  IF _refund_kind = 'credit' THEN
    UPDATE public.customers SET balance_yer = balance_yer - v_total, updated_at = now()
      WHERE id = _customer_id;
  ELSE
    INSERT INTO public.cash_transactions (source_type, source_id, currency_code, amount, rate_to_yer,
      payment_method, affects_drawer, created_by)
      VALUES ('return', v_return_id, _currency_code, -(v_total / _rate_to_yer), _rate_to_yer,
        coalesce(nullif(btrim(_payment_method),''),'نقدي'), true, auth.uid());
  END IF;
  RETURN v_return_id;
END $$;

REVOKE ALL ON FUNCTION public.post_return(uuid,uuid,uuid,text,uuid,text,numeric,text,text,text,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.post_return(uuid,uuid,uuid,text,uuid,text,numeric,text,text,text,jsonb) TO authenticated;

DO $$
DECLARE def text;
BEGIN
  SELECT pg_get_functiondef('public.post_return(uuid,uuid,uuid,text,uuid,text,numeric,text,text,text,jsonb)'::regprocedure) INTO def;
  def := replace(def, 'SELECT 一根1', 'SELECT 1');
  def := replace(def, '_refund_kind俄罗斯', '_refund_kind');
  EXECUTE def;
END $$;