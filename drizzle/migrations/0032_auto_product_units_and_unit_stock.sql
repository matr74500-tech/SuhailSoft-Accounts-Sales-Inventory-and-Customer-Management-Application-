INSERT INTO public.units(name,factor) VALUES ('نص شدة',5),('نص درزن',6),('شدة',10),('درزن',12),('كرتون',1),('نص كرتون',1) ON CONFLICT (name) DO NOTHING;

CREATE OR REPLACE FUNCTION public.sync_default_product_units(_product uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE cap numeric;
BEGIN
  SELECT pack_capacity INTO cap FROM public.products WHERE id=_product;
  INSERT INTO public.product_units(product_id,unit_name,factor,is_base,sort_order)
  VALUES (_product,'حبة',1,true,0),(_product,'نص شدة',5,false,1),(_product,'نص درزن',6,false,2),
         (_product,'شدة',10,false,3),(_product,'درزن',12,false,4)
  ON CONFLICT (product_id,unit_name) DO UPDATE SET factor=EXCLUDED.factor,is_base=EXCLUDED.is_base,sort_order=EXCLUDED.sort_order;
  IF coalesce(cap,1) > 1 THEN
    INSERT INTO public.product_units(product_id,unit_name,factor,is_base,sort_order)
    VALUES (_product,'نص كرتون',cap/2,false,5),(_product,'كرتون',cap,false,6)
    ON CONFLICT (product_id,unit_name) DO UPDATE SET factor=EXCLUDED.factor,sort_order=EXCLUDED.sort_order;
  ELSE
    DELETE FROM public.product_units WHERE product_id=_product AND unit_name IN ('كرتون','نص كرتون');
  END IF;
END $$;
REVOKE EXECUTE ON FUNCTION public.sync_default_product_units(uuid) FROM public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.trg_sync_default_product_units()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN PERFORM public.sync_default_product_units(NEW.id); RETURN NEW; END $$;
REVOKE EXECUTE ON FUNCTION public.trg_sync_default_product_units() FROM public, anon, authenticated;

DROP TRIGGER IF EXISTS products_default_units ON public.products;
CREATE TRIGGER products_default_units AFTER INSERT OR UPDATE OF pack_capacity ON public.products
FOR EACH ROW EXECUTE FUNCTION public.trg_sync_default_product_units();

CREATE OR REPLACE FUNCTION public.trg_keep_default_product_units()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN
  IF pg_trigger_depth() = 1 AND EXISTS(SELECT 1 FROM public.products WHERE id=OLD.product_id) THEN
    PERFORM public.sync_default_product_units(OLD.product_id);
  END IF;
  RETURN NULL;
END $$;
REVOKE EXECUTE ON FUNCTION public.trg_keep_default_product_units() FROM public, anon, authenticated;
DROP TRIGGER IF EXISTS product_units_keep_defaults ON public.product_units;
CREATE TRIGGER product_units_keep_defaults AFTER DELETE ON public.product_units
FOR EACH STATEMENT EXECUTE FUNCTION public.trg_keep_default_product_units();

DO $$ DECLARE r record; BEGIN FOR r IN SELECT id FROM public.products LOOP PERFORM public.sync_default_product_units(r.id); END LOOP; END $$;

CREATE OR REPLACE FUNCTION public.post_sale(_id uuid)
 RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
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
  FOR line IN SELECT si.product_id,coalesce(si.warehouse_id,inv.warehouse_id) AS wh_id,
      sum((si.quantity+coalesce(si.bonus_qty,0))*coalesce((SELECT u.factor FROM public.product_units u WHERE u.product_id=si.product_id AND u.unit_name=si.unit_name AND u.factor>0 LIMIT 1),1)) AS total_qty
    FROM public.sales_items si WHERE si.invoice_id=inv.id GROUP BY si.product_id,coalesce(si.warehouse_id,inv.warehouse_id) ORDER BY si.product_id LOOP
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