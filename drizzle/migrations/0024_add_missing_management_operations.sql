CREATE OR REPLACE FUNCTION public.save_price_category(_id uuid, _name text, _description text, _multiplier numeric, _active boolean)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_id uuid;
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','sales_reps') OR NOT public.employee_can(auth.uid(),'actions','sales_reps.manage') THEN
    RAISE EXCEPTION 'غير مصرح بإدارة فئات الأسعار';
  END IF;
  IF nullif(btrim(_name),'') IS NULL THEN RAISE EXCEPTION 'اسم فئة السعر مطلوب'; END IF;
  IF _multiplier IS NULL OR _multiplier <= 0 THEN RAISE EXCEPTION 'معامل التحويل يجب أن يكون أكبر من صفر'; END IF;
  IF _id IS NULL THEN
    INSERT INTO public.price_categories AS pc (name, description, multiplier, active, created_by)
    VALUES (btrim(_name), nullif(btrim(_description),''), _multiplier, coalesce(_active,true), auth.uid())
    RETURNING pc.id INTO v_id;
  ELSE
    UPDATE public.price_categories pc
      SET name=btrim(_name), description=nullif(btrim(_description),''), multiplier=_multiplier, active=coalesce(_active,true)
      WHERE pc.id=_id RETURNING pc.id INTO v_id;
    IF v_id IS NULL THEN RAISE EXCEPTION 'فئة السعر غير موجودة'; END IF;
  END IF;
  RETURN v_id;
END $$;
REVOKE ALL ON FUNCTION public.save_price_category(uuid,text,text,numeric,boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.save_price_category(uuid,text,text,numeric,boolean) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.delete_sales_representative(_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','sales_reps') OR NOT public.employee_can(auth.uid(),'actions','sales_reps.manage') THEN
    RAISE EXCEPTION 'غير مصرح بإدارة المناديب';
  END IF;
  IF EXISTS (SELECT 1 FROM public.rep_commissions rc WHERE rc.rep_id=_id)
     OR EXISTS (SELECT 1 FROM public.customers c WHERE c.sales_rep_id=_id)
     OR EXISTS (SELECT 1 FROM public.sales_invoices si WHERE si.sales_rep_id=_id)
     OR EXISTS (SELECT 1 FROM public.sales_orders so WHERE so.sales_rep_id=_id)
     OR EXISTS (SELECT 1 FROM public.quotations qt WHERE qt.sales_rep_id=_id)
     OR EXISTS (SELECT 1 FROM public.delivery_notes dn WHERE dn.sales_rep_id=_id)
     OR EXISTS (SELECT 1 FROM public.sales_returns sr WHERE sr.sales_rep_id=_id) THEN
    RAISE EXCEPTION 'لا يمكن حذف مندوب مرتبط بعمولات أو عملاء أو مستندات؛ عطّله بدلاً من الحذف';
  END IF;
  DELETE FROM public.sales_representatives r WHERE r.id=_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'المندوب غير موجود'; END IF;
END $$;
REVOKE ALL ON FUNCTION public.delete_sales_representative(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_sales_representative(uuid) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.delete_general_expense(_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE ex public.general_expenses;
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','expenses') OR NOT public.employee_can(auth.uid(),'actions','expenses.manage') THEN
    RAISE EXCEPTION 'غير مصرح بإدارة المصروفات';
  END IF;
  SELECT * INTO ex FROM public.general_expenses ge WHERE ge.id=_id FOR UPDATE;
  IF ex.id IS NULL THEN RAISE EXCEPTION 'المصروف غير موجود'; END IF;
  IF EXISTS (SELECT 1 FROM public.daily_cash_closings dc WHERE dc.business_date=ex.expense_date AND dc.currency_code=ex.currency_code) THEN
    RAISE EXCEPTION 'تم إقفال الصندوق لهذه العملة في تاريخ المصروف؛ لا يمكن حذفه';
  END IF;
  DELETE FROM public.general_expenses ge WHERE ge.id=_id;
  IF ex.cash_transaction_id IS NOT NULL THEN
    DELETE FROM public.cash_transactions ct WHERE ct.id=ex.cash_transaction_id AND ct.source_type='expense';
  END IF;
END $$;
REVOKE ALL ON FUNCTION public.delete_general_expense(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_general_expense(uuid) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.restore_customer(_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NOT public.employee_can(auth.uid(),'pages','customers') OR NOT public.employee_can(auth.uid(),'actions','customers.manage') THEN
    RAISE EXCEPTION 'غير مصرح بإدارة العملاء';
  END IF;
  UPDATE public.customers c SET active=true, updated_at=now() WHERE c.id=_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'العميل غير موجود'; END IF;
END $$;
REVOKE ALL ON FUNCTION public.restore_customer(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.restore_customer(uuid) TO authenticated, service_role;
NOTIFY pgrst, 'reload schema';