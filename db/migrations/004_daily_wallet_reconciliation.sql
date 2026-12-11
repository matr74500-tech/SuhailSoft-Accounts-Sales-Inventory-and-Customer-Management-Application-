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
