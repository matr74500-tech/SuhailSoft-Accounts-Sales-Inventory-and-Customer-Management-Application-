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
  UPDATE public.sales_invoices SET status='posted',posted_at=now(),updated_at=now() WHERE id=inv.id;
END $function$;