ALTER TABLE public.vouchers ADD COLUMN IF NOT EXISTS supplier_id uuid REFERENCES public.suppliers(id) ON DELETE RESTRICT;
ALTER TABLE public.vouchers ADD COLUMN IF NOT EXISTS wallet_id uuid REFERENCES public.wallets_(id) ON DELETE RESTRICT;
CREATE INDEX IF NOT EXISTS vouchers_supplier_id_idx ON public.vouchers(supplier_id);
CREATE INDEX IF NOT EXISTS vouchers_wallet_id_idx ON public.vouchers(wallet_id);

CREATE OR REPLACE FUNCTION public.save_voucher_draft(_id uuid,_kind text,_customer_id uuid,_payee text,_category text,_amount numeric,_currency_code text,_rate_to_yer numeric,_payment_method text,_affects_drawer boolean,_notes text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $function$
DECLARE voucher_id uuid; voucher_status text; current_rate numeric;
BEGIN
 IF NOT public.employee_can(auth.uid(),'pages','cash') OR NOT public.employee_can(auth.uid(),'actions','cash.manage') THEN RAISE EXCEPTION 'غير مصرح بإدارة السندات'; END IF;
 IF _kind NOT IN ('receipt','payment') OR _amount IS NULL OR _amount<=0 OR _rate_to_yer IS NULL OR _rate_to_yer<=0 THEN RAISE EXCEPTION 'بيانات السند غير صالحة'; END IF;
 SELECT rate_to_yer INTO current_rate FROM public.exchange_rates WHERE currency_code=_currency_code ORDER BY effective_at DESC,created_at DESC LIMIT 1;
 IF current_rate IS NULL OR current_rate<>_rate_to_yer THEN RAISE EXCEPTION 'سعر الصرف غير محدث'; END IF;
 IF _customer_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.customers WHERE id=_customer_id AND active) THEN RAISE EXCEPTION 'العميل غير موجود أو غير نشط'; END IF;
 IF _id IS NULL THEN
  INSERT INTO public.vouchers(kind,customer_id,supplier_id,wallet_id,payee,category,amount,currency_code,exchange_rate_to_yer,payment_method,affects_drawer,notes,created_by)
  VALUES(_kind,_customer_id,CASE WHEN _kind='payment' THEN (SELECT id FROM public.suppliers WHERE name=nullif(btrim(_payee),'') LIMIT 1) END,
   (SELECT id FROM public.wallets_ WHERE name=_payment_method AND is_active LIMIT 1),nullif(btrim(_payee),''),
   coalesce(nullif(btrim(_category),''),'عام'),_amount,_currency_code,_rate_to_yer,coalesce(_payment_method,'نقدي'),coalesce(_affects_drawer,true),_notes,auth.uid())RETURNING id INTO voucher_id;
 ELSE
  SELECT status INTO voucher_status FROM public.vouchers WHERE id=_id AND created_by=auth.uid() FOR UPDATE;
  IF voucher_status IS NULL THEN
   INSERT INTO public.vouchers(id,kind,customer_id,supplier_id,wallet_id,payee,category,amount,currency_code,exchange_rate_to_yer,payment_method,affects_drawer,notes,created_by)
   VALUES(_id,_kind,_customer_id,CASE WHEN _kind='payment' THEN (SELECT id FROM public.suppliers WHERE name=nullif(btrim(_payee),'') LIMIT 1) END,
    (SELECT id FROM public.wallets_ WHERE name=_payment_method AND is_active LIMIT 1),nullif(btrim(_payee),''),
    coalesce(nullif(btrim(_category),''),'عام'),_amount,_currency_code,_rate_to_yer,coalesce(_payment_method,'نقدي'),coalesce(_affects_drawer,true),_notes,auth.uid()); voucher_id:=_id;
  ELSE
   IF voucher_status<>'draft' THEN RAISE EXCEPTION 'لا يمكن تعديل سند غير مسودة'; END IF;
   UPDATE public.vouchers SET kind=_kind,customer_id=_customer_id,supplier_id=CASE WHEN _kind='payment' THEN (SELECT id FROM public.suppliers WHERE name=nullif(btrim(_payee),'') LIMIT 1) ELSE NULL END,
    wallet_id=(SELECT id FROM public.wallets_ WHERE name=_payment_method AND is_active LIMIT 1),payee=nullif(btrim(_payee),''),
    category=coalesce(nullif(btrim(_category),''),'عام'),amount=_amount,currency_code=_currency_code,exchange_rate_to_yer=_rate_to_yer,
    payment_method=coalesce(_payment_method,'نقدي'),affects_drawer=coalesce(_affects_drawer,true),notes=_notes WHERE id=_id; voucher_id:=_id;
  END IF;
 END IF; RETURN voucher_id;
END $function$;
