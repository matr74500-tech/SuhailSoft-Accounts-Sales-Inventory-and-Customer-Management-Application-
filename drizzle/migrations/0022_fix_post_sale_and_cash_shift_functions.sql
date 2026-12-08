CREATE OR REPLACE FUNCTION public.post_sale(_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
    INSERT INTO public.stock_movements(product_id,warehouse_id,kind,quantity,user_id,note,operation_id) VALUES(line.product_id,line.wh_id,'sale',-line.total_qty,auth.uid(),'فاتورة بيع '||coalesce(inv.number::text,inv.id::text),inv.operation_id);
  END LOOP;
  due_yer:=greatest(0,inv.total_yer-inv.paid_amount*inv.exchange_rate_to_yer);
  IF inv.customer_id IS NOT NULL THEN UPDATE public.customers SET balance_yer=balance_yer+due_yer,last_sale_at=now(),updated_at=now() WHERE id=inv.customer_id; END IF;
  IF inv.paid_amount>0 AND inv.affects_drawer THEN INSERT INTO public.cash_transactions(source_type,source_id,currency_code,amount,rate_to_yer,payment_method,affects_drawer,created_by) VALUES('sale',inv.id,inv.currency_code,inv.paid_amount,inv.exchange_rate_to_yer,inv.payment_method,true,auth.uid()); END IF;
  UPDATE public.sales_invoices SET status='posted',posted_at=now() WHERE id=inv.id;
END $function$;

CREATE OR REPLACE FUNCTION public.open_cash_shift(_opening jsonb DEFAULT '{}'::jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
    FOR item IN SELECT e.key AS k, e.value AS v FROM jsonb_each(_opening) e LOOP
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
END $function$;

CREATE OR REPLACE FUNCTION public.close_cash_shift(_id uuid, _counts jsonb, _notes text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
  FOR item IN SELECT e.key AS k, e.value AS v FROM jsonb_each(_counts) e LOOP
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
END $function$;