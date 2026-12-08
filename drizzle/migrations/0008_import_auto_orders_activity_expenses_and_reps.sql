CREATE OR REPLACE FUNCTION public.post_return_offline(
  _operation_id uuid, _invoice_id uuid, _customer_id uuid, _customer_name text,
  _warehouse uuid, _currency_code text, _rate_to_yer numeric, _refund_kind text,
  _payment_method text, _notes text, _items jsonb
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.offline_operation_receipts WHERE operation_id = _operation_id) THEN
    RETURN (SELECT id FROM public.sales_returns WHERE operation_id = _operation_id);
  END IF;
  INSERT INTO public.offline_operation_receipts (operation_id, operation_kind, user_id)
    VALUES (_operation_id, 'post_return', auth.uid());
  RETURN public.post_return(_operation_id, _invoice_id, _customer_id, _customer_name, _warehouse,
    _currency_code, _rate_to_yer, _refund_kind, _payment_method, _notes, _items);
END $$;

REVOKE ALL ON FUNCTION public.post_return_offline(uuid,uuid,uuid,text,uuid,text,numeric,text,text,text,jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.post_return_offline(uuid,uuid,uuid,text,uuid,text,numeric,text,text,text,jsonb) TO authenticated;

ALTER TABLE public.suppliers
  ADD COLUMN IF NOT EXISTS po_method text NOT NULL DEFAULT 'manual'
  CHECK (po_method IN ('auto','manual'));

CREATE OR REPLACE FUNCTION public.generate_purchase_orders()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  grp record; v_items jsonb; v_order uuid; v_method text;
  v_drafts int := 0; v_submitted int := 0;
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','purchase_orders')
    OR NOT public.employee_can(auth.uid(),'actions','purchase_orders.manage') THEN
    RAISE EXCEPTION 'غير مصرح بتوليد أوامر الشراء';
  END IF;
  FOR grp IN
    SELECT DISTINCT ps.supplier_id, st.warehouse_id
    FROM public.stock st
    JOIN public.products p ON p.id = st.product_id
    JOIN public.product_suppliers ps ON ps.product_id = st.product_id AND ps.is_primary
    JOIN public.suppliers s ON s.id = ps.supplier_id AND s.active
    WHERE p.reorder_level > 0 AND p.reorder_qty > 0
      AND st.quantity <= p.reorder_level
      AND NOT EXISTS (
        SELECT 1 FROM public.purchase_order_items poi
        JOIN public.purchase_orders po ON po.id = poi.order_id
        WHERE poi.product_id = st.product_id
          AND po.warehouse_id = st.warehouse_id
          AND po.status IN ('draft','ordered')
      )
  LOOP
    SELECT coalesce(jsonb_agg(
             jsonb_build_object('product_id', x.product_id, 'quantity', x.qty, 'unit_cost', x.cost)
             ORDER BY x.product_id), '[]'::jsonb)
      INTO v_items
    FROM (
      SELECT st.product_id, p.reorder_qty AS qty, coalesce(nullif(ps.last_cost, 0), p.cost) AS cost
      FROM public.stock st
      JOIN public.products p ON p.id = st.product_id
      JOIN public.product_suppliers ps ON ps.product_id = st.product_id AND ps.is_primary
      WHERE ps.supplier_id = grp.supplier_id
        AND st.warehouse_id = grp.warehouse_id
        AND p.reorder_level > 0 AND p.reorder_qty > 0
        AND st.quantity <= p.reorder_level
        AND NOT EXISTS (
          SELECT 1 FROM public.purchase_order_items poi
          JOIN public.purchase_orders po ON po.id = poi.order_id
          WHERE poi.product_id = st.product_id
            AND po.warehouse_id = st.warehouse_id
            AND po.status IN ('draft','ordered')
        )
    ) x;
    IF v_items IS NULL OR jsonb_array_length(v_items) = 0 THEN CONTINUE; END IF;
    INSERT INTO public.purchase_orders (supplier_id, warehouse_id, status, notes, created_by)
      VALUES (grp.supplier_id, grp.warehouse_id, 'draft', 'طلب شراء تلقائي', auth.uid())
      RETURNING id INTO v_order;
    INSERT INTO public.purchase_order_items (order_id, product_id, quantity, unit_cost)
      SELECT v_order, (i->>'product_id')::uuid, (i->>'quantity')::numeric, (i->>'unit_cost')::numeric
      FROM jsonb_array_elements(v_items) i;
    v_drafts := v_drafts + 1;
    SELECT po_method INTO v_method FROM public.suppliers WHERE id = grp.supplier_id;
    IF v_method = 'auto' THEN
      UPDATE public.purchase_orders SET status = 'ordered', submitted_at = now() WHERE id = v_order;
      v_submitted := v_submitted + 1;
    END IF;
  END LOOP;
  RETURN jsonb_build_object('drafts', v_drafts, 'submitted', v_submitted);
END $$;

CREATE OR REPLACE FUNCTION public.set_supplier_order_method(_id uuid, _method text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT (
       (public.employee_can(auth.uid(),'pages','settings') AND public.employee_can(auth.uid(),'actions','settings.manage'))
    OR (public.employee_can(auth.uid(),'pages','purchase_orders') AND public.employee_can(auth.uid(),'actions','purchase_orders.manage'))
    OR (public.employee_can(auth.uid(),'pages','suppliers') AND public.employee_can(auth.uid(),'actions','suppliers.manage'))
  ) THEN RAISE EXCEPTION 'غير مصرح بتعديل إعداد المورد'; END IF;
  IF _method NOT IN ('auto','manual') THEN RAISE EXCEPTION 'طريقة غير صالحة'; END IF;
  UPDATE public.suppliers SET po_method = _method, updated_at = now() WHERE id = _id AND active;
  IF NOT FOUND THEN RAISE EXCEPTION 'المورد غير موجود'; END IF;
END $$;

REVOKE ALL ON FUNCTION public.generate_purchase_orders() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.set_supplier_order_method(uuid,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.generate_purchase_orders() TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_supplier_order_method(uuid,text) TO authenticated;

CREATE TABLE IF NOT EXISTS public.system_activity_log (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id uuid,
  username text,
  action text NOT NULL,
  entity_type text,
  entity_id uuid,
  details jsonb DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS system_activity_log_created_at ON public.system_activity_log (created_at DESC);
CREATE INDEX IF NOT EXISTS system_activity_log_user ON public.system_activity_log (user_id);
CREATE INDEX IF NOT EXISTS system_activity_log_action ON public.system_activity_log (action);
GRANT SELECT ON public.system_activity_log TO authenticated;
GRANT ALL ON public.system_activity_log TO service_role;
ALTER TABLE public.system_activity_log ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read system activity log" ON public.system_activity_log FOR SELECT TO authenticated
  USING (public.employee_can(auth.uid(),'pages','activity_log')
    OR public.employee_can(auth.uid(),'pages','reports')
    OR (select public.has_role((select auth.uid()),'admin')));
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_publication_tables
    WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='system_activity_log'
  ) THEN ALTER PUBLICATION supabase_realtime ADD TABLE public.system_activity_log; END IF;
END $$;

CREATE OR REPLACE FUNCTION public.log_system_activity(
  _action text, _entity_type text DEFAULT NULL, _entity_id uuid DEFAULT NULL, _details jsonb DEFAULT '{}'::jsonb
) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE v_username text;
BEGIN
  SELECT username INTO v_username FROM public.profiles WHERE id=auth.uid();
  INSERT INTO public.system_activity_log (user_id, username, action, entity_type, entity_id, details)
    VALUES (auth.uid(), coalesce(v_username, auth.uid()::text), _action, _entity_type, _entity_id, _details);
END $$;
REVOKE ALL ON FUNCTION public.log_system_activity(text,text,uuid,jsonb) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.log_system_activity(text,text,uuid,jsonb) TO authenticated;

ALTER TABLE public.cash_transactions DROP CONSTRAINT IF EXISTS cash_transactions_source_type_check;
ALTER TABLE public.cash_transactions ADD CONSTRAINT cash_transactions_source_type_check
  CHECK (source_type IN ('sale','voucher','return','expense','rep_commission'));

CREATE TABLE IF NOT EXISTS public.general_expenses (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  number bigint GENERATED BY DEFAULT AS IDENTITY UNIQUE,
  expense_type text NOT NULL DEFAULT 'operational' CHECK (expense_type IN ('daily','monthly','recurring','operational')),
  category text NOT NULL,
  description text,
  amount numeric NOT NULL CHECK (amount > 0),
  currency_code text NOT NULL REFERENCES public.currencies(code),
  rate_to_yer numeric NOT NULL CHECK (rate_to_yer > 0),
  expense_date date NOT NULL DEFAULT CURRENT_DATE,
  cash_transaction_id uuid REFERENCES public.cash_transactions(id) ON DELETE SET NULL,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS general_expenses_date ON public.general_expenses (expense_date DESC);
CREATE INDEX IF NOT EXISTS general_expenses_type ON public.general_expenses (expense_type);
CREATE INDEX IF NOT EXISTS general_expenses_cash_tx ON public.general_expenses (cash_transaction_id);
GRANT SELECT ON public.general_expenses TO authenticated;
GRANT ALL ON public.general_expenses TO service_role;
ALTER TABLE public.general_expenses ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read general expenses" ON public.general_expenses FOR SELECT TO authenticated
  USING (public.employee_can(auth.uid(),'pages','expenses') OR public.employee_can(auth.uid(),'pages','cash') OR public.employee_can(auth.uid(),'pages','reports'));
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='general_expenses') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.general_expenses;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.record_general_expense(
  _expense_type text, _category text, _description text, _amount numeric,
  _currency_code text, _rate_to_yer numeric, _expense_date date, _payment_method text
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE expense_id uuid; tx_id uuid; v_affects boolean := true;
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','expenses')
     OR NOT public.employee_can(auth.uid(),'actions','expenses.manage') THEN
    RAISE EXCEPTION 'غير مصرح بتسجيل المصروفات';
  END IF;
  IF _amount IS NULL OR _amount <= 0 THEN RAISE EXCEPTION 'المبلغ غير صالح'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.currencies WHERE code=_currency_code AND active) THEN RAISE EXCEPTION 'العملة غير موجودة أو غير نشطة'; END IF;
  IF _expense_type NOT IN ('daily','monthly','recurring','operational') THEN RAISE EXCEPTION 'نوع مصروف غير صالح'; END IF;
  INSERT INTO public.general_expenses (expense_type, category, description, amount, currency_code, rate_to_yer, expense_date, created_by)
    VALUES (_expense_type, _category, _description, _amount, _currency_code, _rate_to_yer, _expense_date, auth.uid())
    RETURNING id INTO expense_id;
  INSERT INTO public.cash_transactions (source_type, source_id, currency_code, amount, rate_to_yer, payment_method, affects_drawer, created_by)
    VALUES ('expense', expense_id, _currency_code, -(_amount / _rate_to_yer), _rate_to_yer,
      coalesce(nullif(btrim(_payment_method),''),'نقدي'), true, auth.uid())
    RETURNING id INTO tx_id;
  UPDATE public.general_expenses SET cash_transaction_id = tx_id WHERE id = expense_id;
  RETURN expense_id;
END $$;

CREATE OR REPLACE FUNCTION public.record_general_expense_offline(
  _operation_id uuid, _expense_type text, _category text, _description text, _amount numeric,
  _currency_code text, _rate_to_yer numeric, _expense_date date, _payment_method text
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.offline_operation_receipts WHERE operation_id = _operation_id) THEN
    RETURN (SELECT id FROM public.general_expenses WHERE id IN (
      SELECT (details->>'expense_id')::uuid FROM public.system_activity_log
      WHERE action = 'record_expense' AND details->>'operation_id' = _operation_id
      LIMIT 1
    ));
  END IF;
  INSERT INTO public.offline_operation_receipts (operation_id, operation_kind, user_id)
    VALUES (_operation_id, 'record_expense', auth.uid());
  RETURN public.record_general_expense(_expense_type, _category, _description, _amount, _currency_code, _rate_to_yer, _expense_date, _payment_method);
END $$;

REVOKE ALL ON FUNCTION public.record_general_expense(text,text,text,numeric,text,numeric,date,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.record_general_expense_offline(uuid,text,text,text,numeric,text,numeric,date,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.record_general_expense(text,text,text,numeric,text,numeric,date,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.record_general_expense_offline(uuid,text,text,text,numeric,text,numeric,date,text) TO authenticated;

CREATE TABLE IF NOT EXISTS public.sales_representatives (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code bigint GENERATED BY DEFAULT AS IDENTITY UNIQUE,
  name text NOT NULL,
  phone text,
  commission_rate numeric NOT NULL DEFAULT 0 CHECK (commission_rate >= 0 AND commission_rate <= 100),
  active boolean NOT NULL DEFAULT true,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS sales_reps_active ON public.sales_representatives (active);
GRANT SELECT ON public.sales_representatives TO authenticated;
GRANT ALL ON public.sales_representatives TO service_role;
ALTER TABLE public.sales_representatives ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read sales representatives" ON public.sales_representatives FOR SELECT TO authenticated
  USING (public.employee_can(auth.uid(),'pages','sales_reps') OR public.employee_can(auth.uid(),'pages','sales') OR public.employee_can(auth.uid(),'pages','reports'));

CREATE TABLE IF NOT EXISTS public.rep_commissions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  rep_id uuid NOT NULL REFERENCES public.sales_representatives(id) ON DELETE CASCADE,
  sale_invoice_id uuid REFERENCES public.sales_invoices(id) ON DELETE SET NULL,
  commission_amount numeric NOT NULL CHECK (commission_amount >= 0),
  period_month date NOT NULL DEFAULT date_trunc('month', now())::date,
  paid boolean NOT NULL DEFAULT false,
  paid_at timestamptz,
  paid_by uuid,
  notes text,
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS rep_commissions_rep ON public.rep_commissions (rep_id);
CREATE INDEX IF NOT EXISTS rep_commissions_period ON public.rep_commissions (period_month);
CREATE INDEX IF NOT EXISTS rep_commissions_paid ON public.rep_commissions (paid);
GRANT SELECT ON public.rep_commissions TO authenticated;
GRANT ALL ON public.rep_commissions TO service_role;
ALTER TABLE public.rep_commissions ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read rep commissions" ON public.rep_commissions FOR SELECT TO authenticated
  USING (public.employee_can(auth.uid(),'pages','sales_reps') OR public.employee_can(auth.uid(),'pages','reports'));
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='sales_representatives') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.sales_representatives;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_publication_tables WHERE pubname='supabase_realtime' AND schemaname='public' AND tablename='rep_commissions') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.rep_commissions;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.save_sales_representative(
  _id uuid, _name text, _phone text, _commission_rate numeric, _active boolean
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE rep_id uuid;
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','sales_reps')
     OR NOT public.employee_can(auth.uid(),'actions','sales_reps.manage') THEN
    RAISE EXCEPTION 'غير مصرح بإدارة المناديب';
  END IF;
  IF _commission_rate IS NULL OR _commission_rate < 0 OR _commission_rate > 100 THEN RAISE EXCEPTION 'نسبة العمولة غير صالحة'; END IF;
  IF _id IS NOT NULL THEN
    UPDATE public.sales_representatives SET name=_name, phone=_phone, commission_rate=_commission_rate, active=_active, updated_at=now()
      WHERE id=_id RETURNING id INTO rep_id;
    IF rep_id IS NULL THEN RAISE EXCEPTION 'المندوب غير موجود'; END IF;
  ELSE
    INSERT INTO public.sales_representatives (name,phone,commission_rate,active,created_by)
      VALUES (_name,_phone,_commission_rate,_active,auth.uid()) RETURNING id INTO rep_id;
  END IF;
  RETURN rep_id;
END $$;

CREATE OR REPLACE FUNCTION public.calculate_rep_commission(_rep_id uuid, _sale_invoice_id uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE rep_record public.sales_representatives; inv_record public.sales_invoices;
  comm_amount numeric; period date; comm_id uuid;
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','sales_reps')
     OR NOT public.employee_can(auth.uid(),'actions','sales_reps.manage') THEN
    RAISE EXCEPTION 'غير مصرح بحساب العمولات';
  END IF;
  SELECT * INTO rep_record FROM public.sales_representatives WHERE id=_rep_id AND active;
  IF NOT FOUND THEN RAISE EXCEPTION 'المندوب غير موجود أو غير نشط'; END IF;
  SELECT * INTO inv_record FROM public.sales_invoices WHERE id=_sale_invoice_id AND status='posted';
  IF NOT FOUND THEN RAISE EXCEPTION 'الفاتورة غير موجودة أو غير مرحّلة'; END IF;
  comm_amount := (inv_record.total_yer * rep_record.commission_rate / 100);
  period := date_trunc('month', inv_record.posted_at)::date;
  INSERT INTO public.rep_commissions (rep_id, sale_invoice_id, commission_amount, period_month, created_by)
    VALUES (_rep_id, _sale_invoice_id, comm_amount, period, auth.uid()) RETURNING id INTO comm_id;
  RETURN comm_id;
END $$;

CREATE OR REPLACE FUNCTION public.pay_rep_commission(_commission_id uuid, _payment_method text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE comm_record public.rep_commissions; rep_record public.sales_representatives; tx_id uuid;
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','sales_reps')
     OR NOT public.employee_can(auth.uid(),'actions','sales_reps.manage') THEN
    RAISE EXCEPTION 'غير مصرح بدفع العمولات';
  END IF;
  SELECT * INTO comm_record FROM public.rep_commissions WHERE id=_commission_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'سجل العمولة غير موجود'; END IF;
  IF comm_record.paid THEN RAISE EXCEPTION 'العمولة مدفوعة بالفعل'; END IF;
  SELECT * INTO rep_record FROM public.sales_representatives WHERE id=comm_record.rep_id;
  UPDATE public.rep_commissions SET paid=true, paid_at=now(), paid_by=auth.uid() WHERE id=_commission_id;
  INSERT INTO public.cash_transactions (source_type, source_id, currency_code, amount, rate_to_yer, payment_method, affects_drawer, created_by)
    VALUES ('rep_commission', _commission_id, 'YER', -(comm_record.commission_amount), 1,
      coalesce(nullif(btrim(_payment_method),''),'نقدي'), true, auth.uid()) RETURNING id INTO tx_id;
END $$;

REVOKE ALL ON FUNCTION public.save_sales_representative(uuid,text,text,numeric,boolean) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.calculate_rep_commission(uuid,uuid) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.pay_rep_commission(uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_sales_representative(uuid,text,text,numeric,boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.calculate_rep_commission(uuid,uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.pay_rep_commission(uuid,text) TO authenticated;