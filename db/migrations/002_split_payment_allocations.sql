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
