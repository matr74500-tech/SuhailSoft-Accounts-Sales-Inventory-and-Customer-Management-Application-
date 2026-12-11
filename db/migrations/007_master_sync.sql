-- Master re-sync: base schema first. Fresh clones can run base + 001-006 + 007; existing DBs can reapply safely.

CREATE TABLE IF NOT EXISTS public.wallets_ (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL UNIQUE,
  account_id uuid NOT NULL REFERENCES public.accounts(id) ON DELETE RESTRICT,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE OR REPLACE FUNCTION public.create_wallet_account()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE acc_code text; acc_parent uuid; acc_id uuid;
BEGIN
  IF NEW.account_id IS NOT NULL THEN RETURN NEW; END IF;
  acc_code := 'W' || upper(substr(md5(NEW.id::text), 1, 8));
  SELECT id INTO acc_parent FROM public.accounts WHERE code='1100';
  INSERT INTO public.accounts(code,name_ar,name_en,parent_id,level,account_type,normal_balance,is_group,is_active,currency_code,sort_order)
  VALUES(acc_code,NEW.name,NEW.name,acc_parent,1,'asset','debit',false,true,'YER',100)
  RETURNING id INTO acc_id;
  NEW.account_id := acc_id;
  RETURN NEW;
END $$;

DROP TRIGGER IF EXISTS wallets_create_account ON public.wallets_;
CREATE TRIGGER wallets_create_account BEFORE INSERT ON public.wallets_ FOR EACH ROW
EXECUTE FUNCTION public.create_wallet_account();

ALTER TABLE public.wallets_ ENABLE ROW LEVEL SECURITY;
DO $$ BEGIN CREATE POLICY "read active wallets" ON public.wallets_ FOR SELECT TO authenticated USING (is_active OR public.has_role((select auth.uid()),'admin')); EXCEPTION WHEN duplicate_object THEN NULL; END $$;
DO $$ BEGIN CREATE POLICY "admin manage wallets" ON public.wallets_ FOR ALL TO authenticated USING(public.has_role((select auth.uid()),'admin')) WITH CHECK(public.has_role((select auth.uid()),'admin')); EXCEPTION WHEN duplicate_object THEN NULL; END $$;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.wallets_ TO authenticated;
GRANT ALL ON public.wallets_ TO service_role;

CREATE OR REPLACE VIEW public.wallets_with_balance WITH (security_invoker = true) AS
SELECT w.id,w.name,w.account_id,a.code AS account_code,a.name_ar AS account_name,w.is_active,w.created_at,
       coalesce((
         SELECT sum(jl.debit_base - jl.credit_base)
         FROM public.journal_lines jl
         JOIN public.journal_entries je ON je.id=jl.journal_entry_id
         WHERE je.status='posted' AND jl.account_id=w.account_id
       ),0)::numeric AS current_balance
FROM public.wallets_ w
JOIN public.accounts a ON a.id=w.account_id;
GRANT SELECT ON public.wallets_with_balance TO authenticated,service_role;

UPDATE public.account_mappings SET debit_account='1000', credit_account='4000' WHERE mapping_code='sale_revenue';

DO $do$
DECLARE def text;
BEGIN
  SELECT pg_get_functiondef(oid) INTO def FROM pg_proc
  WHERE proname='fn_generate_sales_journal' AND pronamespace='public'::regnamespace;
  IF def IS NOT NULL THEN
    def := replace(def,$old$  v_pay_acc := public.fn_mapped_account(CASE WHEN coalesce(inv.affects_drawer, false) THEN 'cash' ELSE 'bank' END);$old$,$new$  SELECT w.account_id INTO v_pay_acc
  FROM public.wallets_ w
  WHERE w.is_active AND w.name = inv.payment_method
  LIMIT 1;

  IF v_pay_acc IS NULL THEN
    v_pay_acc := public.fn_mapped_account(CASE WHEN coalesce(inv.affects_drawer, false) THEN 'cash' ELSE 'bank' END);
  END IF;$new$);
    EXECUTE def;
  END IF;
END $do$;

CREATE OR REPLACE FUNCTION public.create_wallet_settlement(
  p_wallet_id uuid,p_direction text,p_amount numeric,p_description text DEFAULT ''
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE w record; cash_acc uuid; source_id uuid; lines jsonb; amt numeric;
BEGIN
  IF NOT public.has_role(auth.uid(),'admin') THEN RAISE EXCEPTION 'غير مصرح'; END IF;
  IF p_direction NOT IN ('deposit','withdrawal') THEN RAISE EXCEPTION 'نوع التسوية غير صحيح'; END IF;
  amt := round(coalesce(p_amount,0),4);
  IF amt <= 0 THEN RAISE EXCEPTION 'المبلغ يجب أن يكون أكبر من صفر'; END IF;
  SELECT id,name,account_id,is_active INTO w FROM public.wallets_ WHERE id=p_wallet_id FOR UPDATE;
  IF w.id IS NULL OR NOT w.is_active THEN RAISE EXCEPTION 'المحفظة غير موجودة أو غير نشطة'; END IF;
  SELECT id INTO cash_acc FROM public.accounts WHERE code='1000' AND is_active LIMIT 1;
  IF cash_acc IS NULL THEN RAISE EXCEPTION 'حساب الصندوق غير موجود أو غير نشط'; END IF;
  source_id := gen_random_uuid();
  IF p_direction='deposit' THEN
    lines := jsonb_build_array(jsonb_build_object('account_id',w.account_id,'debit',amt,'credit',0),jsonb_build_object('account_id',cash_acc,'debit',0,'credit',amt));
  ELSE
    lines := jsonb_build_array(jsonb_build_object('account_id',cash_acc,'debit',amt,'credit',0),jsonb_build_object('account_id',w.account_id,'debit',0,'credit',amt));
  END IF;
  RETURN public.fn_post_journal('manual','wallet_settlement',source_id,'WALLET-'||left(source_id::text,8),coalesce(nullif(trim(p_description),''),p_direction||' - '||w.name),current_date,lines);
END $$;
GRANT EXECUTE ON FUNCTION public.create_wallet_settlement(uuid,text,numeric,text) TO authenticated;


ALTER TABLE public.payment_allocations ADD COLUMN IF NOT EXISTS payment_method text;
ALTER TABLE public.payment_allocations ADD COLUMN IF NOT EXISTS wallet_id uuid REFERENCES public.wallets_(id) ON DELETE RESTRICT;
ALTER TABLE public.payment_allocations ADD COLUMN IF NOT EXISTS allocation_type text NOT NULL DEFAULT 'invoice_allocation';
ALTER TABLE public.payment_allocations ALTER COLUMN voucher_id DROP NOT NULL;
CREATE INDEX IF NOT EXISTS payment_allocations_sales_invoice_idx ON public.payment_allocations(invoice_id,allocation_type);
ALTER TABLE public.cash_transactions DROP CONSTRAINT IF EXISTS cash_transactions_source_type_source_id_key;
ALTER TABLE public.cash_transactions DROP CONSTRAINT IF EXISTS cash_transactions_source_type_source_id_payment_method_key;
ALTER TABLE public.cash_transactions ADD CONSTRAINT cash_transactions_source_type_source_id_payment_method_key UNIQUE(source_type,source_id,payment_method);

CREATE OR REPLACE FUNCTION public.fn_generate_sales_journal(p_invoice_id uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $function$
DECLARE inv public.sales_invoices; v_total numeric; v_tax numeric; v_paid numeric; v_due numeric; v_cogs numeric; v_pay_acc uuid; v_lines jsonb; v_payment_lines jsonb;
BEGIN
 SELECT * INTO inv FROM public.sales_invoices WHERE id=p_invoice_id; IF inv.id IS NULL THEN RAISE EXCEPTION 'الفاتورة غير موجودة'; END IF;
 v_total:=round(coalesce(inv.total_yer,0),4); v_tax:=least(round(coalesce(inv.tax_yer,0),4),v_total); v_paid:=least(round(coalesce(inv.paid_amount,0)*coalesce(inv.exchange_rate_to_yer,1),4),v_total); v_due:=v_total-v_paid;
 SELECT coalesce(round(sum((si.quantity+coalesce(si.bonus_qty,0))*coalesce(p.cost,0)),4),0) INTO v_cogs FROM public.sales_items si JOIN public.products p ON p.id=si.product_id WHERE si.invoice_id=p_invoice_id;
 SELECT jsonb_agg(jsonb_build_object('account_id',x.account_id,'debit',x.amt,'credit',0)) INTO v_payment_lines FROM (
   SELECT round(pa.amount*coalesce(inv.exchange_rate_to_yer,1),4) amt,coalesce(
    (SELECT w.account_id FROM public.wallets_ w WHERE w.id=pa.wallet_id AND w.is_active),
    (SELECT w.account_id FROM public.wallets_ w WHERE w.is_active AND w.name=pa.payment_method LIMIT 1),
    public.fn_mapped_account(CASE WHEN pa.payment_method='cash' THEN 'cash' ELSE 'bank' END)) account_id
   FROM public.payment_allocations pa WHERE pa.invoice_id=p_invoice_id AND pa.allocation_type='sales_payment' AND pa.amount>0)x WHERE x.amt>0;
 IF v_payment_lines IS NULL OR v_payment_lines='[]'::jsonb THEN
   SELECT w.account_id INTO v_pay_acc FROM public.wallets_ w WHERE w.is_active AND w.name=inv.payment_method LIMIT 1;
   IF v_pay_acc IS NULL THEN v_pay_acc:=public.fn_mapped_account(CASE WHEN coalesce(inv.affects_drawer,false) THEN 'cash' ELSE 'bank' END); END IF;
   v_payment_lines:=jsonb_build_array(jsonb_build_object('account_id',v_pay_acc,'debit',v_paid,'credit',0)); END IF;
 v_lines:=v_payment_lines||jsonb_build_array(
  jsonb_build_object('account_id',public.fn_mapped_account('accounts_receivable'),'debit',v_due,'credit',0,'party_type',CASE WHEN inv.customer_id IS NOT NULL THEN 'customer' END,'party_id',inv.customer_id),
  jsonb_build_object('account_id',public.fn_mapped_account('sales_revenue'),'debit',0,'credit',v_total-v_tax),
  jsonb_build_object('account_id',public.fn_mapped_account('vat_output'),'debit',0,'credit',v_tax),
  jsonb_build_object('account_id',public.fn_mapped_account('cogs'),'debit',v_cogs,'credit',0),
  jsonb_build_object('account_id',public.fn_mapped_account('inventory'),'debit',0,'credit',v_cogs));
 RETURN public.fn_post_journal('sales','sales_invoice',inv.id,coalesce(inv.display_number,inv.number::text),'قيد فاتورة بيع '||coalesce(inv.display_number,inv.number::text,inv.id::text),coalesce(inv.document_date,inv.posted_at::date,current_date),v_lines);
END $function$;

CREATE OR REPLACE FUNCTION public.post_sale_with_payments(_id uuid,_payments jsonb,_operation_id uuid DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE p jsonb; pm text; amt numeric; wid uuid;
BEGIN
 IF _operation_id IS NOT NULL AND EXISTS(SELECT 1 FROM public.offline_operation_receipts WHERE operation_id=_operation_id) THEN RETURN; END IF;
 DELETE FROM public.payment_allocations WHERE invoice_id=_id AND allocation_type='sales_payment';
 FOR p IN SELECT * FROM jsonb_array_elements(coalesce(_payments,'[]'::jsonb)) LOOP
   amt:=round(coalesce((p->>'amount')::numeric,0),4); pm:=coalesce(p->>'payment_method',p->>'method','cash'); wid:=nullif(p->>'wallet_id','')::uuid;
   IF amt<=0 THEN CONTINUE; END IF; IF wid IS NULL THEN SELECT id INTO wid FROM public.wallets_ WHERE name=pm AND is_active LIMIT 1; END IF;
   INSERT INTO public.payment_allocations(voucher_id,invoice_id,amount,payment_method,wallet_id,allocation_type)VALUES(NULL,_id,amt,pm,wid,'sales_payment');
 END LOOP; PERFORM public.post_sale_offline(_id,_operation_id);
 DELETE FROM public.cash_transactions WHERE source_type='sale'AND source_id=_id;
 INSERT INTO public.cash_transactions(source_type,source_id,currency_code,amount,rate_to_yer,payment_method,affects_drawer,created_by)
 SELECT'sale',_id,inv.currency_code,sum(pa.amount),coalesce(inv.exchange_rate_to_yer,1),pa.payment_method,(pa.payment_method='cash'),auth.uid()
 FROM public.payment_allocations pa CROSS JOIN(SELECT*FROM public.sales_invoices WHERE id=_id)inv
 WHERE pa.invoice_id=_id AND pa.allocation_type='sales_payment'AND pa.amount>0
 GROUP BY pa.payment_method,inv.currency_code,inv.exchange_rate_to_yer;
 IF _operation_id IS NOT NULL THEN INSERT INTO public.offline_operation_receipts(operation_id,operation_kind,user_id)VALUES(_operation_id,'post_sale_with_payments',auth.uid())ON CONFLICT(operation_id)DO NOTHING; END IF;
END $$; GRANT EXECUTE ON FUNCTION public.post_sale_with_payments(uuid,jsonb,uuid) TO authenticated;


ALTER TABLE public.vouchers ADD COLUMN IF NOT EXISTS supplier_id uuid REFERENCES public.suppliers(id) ON DELETE RESTRICT;
ALTER TABLE public.vouchers ADD COLUMN IF NOT EXISTS wallet_id uuid REFERENCES public.wallets_(id) ON DELETE RESTRICT;
CREATE INDEX IF NOT EXISTS vouchers_supplier_id_idx ON public.vouchers(supplier_id);
CREATE INDEX IF NOT EXISTS vouchers_wallet_id_idx ON public.vouchers(wallet_id);

CREATE OR REPLACE FUNCTION public.fn_generate_voucher_journal(p_voucher_id uuid)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $function$
DECLARE v public.vouchers; v_amt numeric; v_pay uuid; v_lines jsonb;
BEGIN
 SELECT * INTO v FROM public.vouchers WHERE id=p_voucher_id; IF v.id IS NULL THEN RAISE EXCEPTION 'السند غير موجود'; END IF;
 v_amt:=round(coalesce(v.amount,0)*coalesce(v.exchange_rate_to_yer,1),4);
 SELECT w.account_id INTO v_pay FROM public.wallets_ w WHERE w.is_active AND w.id=v.wallet_id LIMIT 1;
 IF v_pay IS NULL THEN SELECT w.account_id INTO v_pay FROM public.wallets_ w WHERE w.is_active AND w.name=v.payment_method LIMIT 1; END IF;
 IF v_pay IS NULL THEN v_pay:=public.fn_mapped_account(CASE WHEN coalesce(v.affects_drawer,false) THEN 'cash' ELSE 'bank' END); END IF;
 IF v.kind='receipt' THEN v_lines:=jsonb_build_array(
   jsonb_build_object('account_id',v_pay,'debit',v_amt,'credit',0),
   jsonb_build_object('account_id',public.fn_mapped_account('accounts_receivable'),'debit',0,'credit',v_amt,'party_type',CASE WHEN v.customer_id IS NOT NULL THEN 'customer' END,'party_id',v.customer_id));
 ELSE v_lines:=jsonb_build_array(
   jsonb_build_object('account_id',public.fn_mapped_account('accounts_payable'),'debit',v_amt,'credit',0,'party_type',CASE WHEN v.supplier_id IS NOT NULL THEN 'supplier' END,'party_id',v.supplier_id),
   jsonb_build_object('account_id',v_pay,'debit',0,'credit',v_amt)); END IF;
 RETURN public.fn_post_journal(CASE WHEN v.kind='receipt' THEN 'receipt' ELSE 'payment' END,'voucher',v.id,coalesce(v.display_number,v.number::text),coalesce(v.notes,'سند '||coalesce(v.display_number,v.number::text)),coalesce(v.document_date,current_date),v_lines);
END $function$;


CREATE OR REPLACE FUNCTION public.reconcile_wallet_daily(
 p_wallet_id uuid,p_actual numeric,p_business_date date DEFAULT current_date
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE w record; expected numeric; actual numeric; diff numeric; source_id uuid; reversal_lines jsonb; wallet_acc uuid; discrepancy_acc uuid; lines jsonb;
BEGIN
 IF NOT public.has_role(auth.uid(),'admin') THEN RAISE EXCEPTION 'غير مصرح'; END IF;
 SELECT id,name,account_id INTO w FROM public.wallets_ WHERE id=p_wallet_id; IF w.id IS NULL THEN RAISE EXCEPTION 'المحفظة غير موجودة'; END IF;
 wallet_acc:=w.account_id; actual:=round(coalesce(p_actual,0),4);
 SELECT je.id INTO source_id FROM public.journal_entries je JOIN public.journal_lines jl ON jl.journal_entry_id=je.id
  WHERE je.source_type='wallet_reconciliation' AND je.entry_date=p_business_date AND jl.account_id=wallet_acc LIMIT 1;
 IF source_id IS NOT NULL THEN
  SELECT jsonb_agg(jsonb_build_object('account_id',jl.account_id,'debit',jl.credit_base,'credit',jl.debit_base,'party_type',jl.party_type,'party_id',jl.party_id,'description',jl.description)ORDER BY jl.line_no)
   INTO reversal_lines FROM public.journal_lines jl WHERE jl.journal_entry_id=source_id;
  PERFORM public.fn_post_journal('manual','wallet_reconciliation_reversal',gen_random_uuid(),'REV-'||left(source_id::text,8),'عكس تسوية محفظة '||w.name||' لإعادة الإقفال',p_business_date,reversal_lines);
 END IF;
 SELECT coalesce(sum(jl.debit_base-jl.credit_base),0)INTO expected FROM public.journal_lines jl JOIN public.journal_entries je ON je.id=jl.journal_entry_id
  WHERE je.status='posted' AND jl.account_id=wallet_acc AND je.entry_date<=p_business_date
   AND NOT(je.entry_date=p_business_date AND je.source_type LIKE 'wallet_reconciliation%');
 diff:=round(actual-expected,4); IF diff=0 THEN RETURN NULL; END IF;
 INSERT INTO public.accounts(code,name_ar,name_en,level,account_type,normal_balance,is_group,is_active,currency_code,sort_order)
 SELECT '6810','عجز المحافظ الإلكترونية','Electronic wallet shortage',1,'expense','debit',false,true,'YER',681 WHERE NOT EXISTS(SELECT 1 FROM public.accounts WHERE code='6810');
 INSERT INTO public.accounts(code,name_ar,name_en,level,account_type,normal_balance,is_group,is_active,currency_code,sort_order)
 SELECT '6820','زيادة المحافظ الإلكترونية','Electronic wallet excess',1,'revenue','credit',false,true,'YER',682 WHERE NOT EXISTS(SELECT 1 FROM public.accounts WHERE code='6820');
 source_id:=gen_random_uuid();
 IF diff>0 THEN SELECT id INTO discrepancy_acc FROM public.accounts WHERE code='6820'; lines:=jsonb_build_array(jsonb_build_object('account_id',wallet_acc,'debit',diff,'credit',0),jsonb_build_object('account_id',discrepancy_acc,'debit',0,'credit',diff));
 ELSE SELECT id INTO discrepancy_acc FROM public.accounts WHERE code='6810'; lines:=jsonb_build_array(jsonb_build_object('account_id',discrepancy_acc,'debit',-diff,'credit',0),jsonb_build_object('account_id',wallet_acc,'debit',0,'credit',-diff)); END IF;
 RETURN public.fn_post_journal('manual','wallet_reconciliation',source_id,'RECON-'||left(source_id::text,8),'تسوية محفظة '||w.name||CASE WHEN diff>0 THEN ' - زيادة' ELSE ' - عجز' END,p_business_date,lines);
END $$;GRANT EXECUTE ON FUNCTION public.reconcile_wallet_daily(uuid,numeric,date) TO authenticated;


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


INSERT INTO public.offline_rpc_allowlist(rpc_name,allowed)VALUES('post_sale_with_payments',true)ON CONFLICT(rpc_name)DO UPDATE SET allowed=true;
