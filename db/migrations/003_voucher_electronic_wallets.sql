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
