INSERT INTO public.accounts(code,name_ar,name_en,level,account_type,normal_balance,is_group,is_active,is_system,requires_party,requires_cost_center,currency_code,sort_order)
SELECT v.code,v.ar,v.en,1,v.t,v.nb,false,true,true,false,false,'YER',v.so FROM (VALUES
 ('3000','أرصدة افتتاحية','Opening balances','equity','credit',30),
 ('4100','إيرادات أخرى','Other income','revenue','credit',41),
 ('5100','مصروفات عامة','General expenses','expense','debit',51)) v(code,ar,en,t,nb,so)
WHERE NOT EXISTS (SELECT 1 FROM public.accounts a WHERE a.code=v.code);

CREATE OR REPLACE FUNCTION public.auto_journal(_type text,_source text,_sid uuid,_num text,_date date,_desc text,_lines jsonb)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE per record; je uuid; l jsonb; n int:=0; acc uuid; dr numeric; cr numeric; td numeric:=0; tc numeric:=0;
BEGIN
  DELETE FROM public.general_ledger WHERE source_table=_source AND source_key=_sid;
  DELETE FROM public.journal_lines WHERE journal_entry_id IN (SELECT id FROM public.journal_entries WHERE idempotency_key=_source||':'||_sid);
  DELETE FROM public.journal_entries WHERE idempotency_key=_source||':'||_sid;
  SELECT p.id,p.fiscal_year_id INTO per FROM public.fiscal_periods p WHERE _date BETWEEN p.start_date AND p.end_date ORDER BY p.start_date LIMIT 1;
  IF per.id IS NULL THEN RETURN; END IF;
  INSERT INTO public.journal_entries(fiscal_year_id,fiscal_period_id,entry_number,entry_date,entry_type,source_type,source_id,source_number,description,status,currency_code,idempotency_key,created_by,posted_by,posted_at)
  VALUES(per.fiscal_year_id,per.id,'AUTO-'||_source||'-'||coalesce(_num,left(_sid::text,8)),_date,_type,_source,_sid,_num,_desc,'posted','YER',_source||':'||_sid,auth.uid(),auth.uid(),now())
  RETURNING id INTO je;
  FOR l IN SELECT * FROM jsonb_array_elements(_lines) LOOP
    dr:=round(coalesce((l->>'dr')::numeric,0),4); cr:=round(coalesce((l->>'cr')::numeric,0),4);
    IF dr<0 THEN cr:=cr-dr; dr:=0; END IF; IF cr<0 THEN dr:=dr-cr; cr:=0; END IF;
    IF dr>cr THEN dr:=dr-cr; cr:=0; ELSE cr:=cr-dr; dr:=0; END IF;
    CONTINUE WHEN dr<0.0001 AND cr<0.0001;
    SELECT id INTO acc FROM public.accounts WHERE code=l->>'code';
    CONTINUE WHEN acc IS NULL;
    n:=n+1; td:=td+dr; tc:=tc+cr;
    INSERT INTO public.journal_lines(journal_entry_id,line_no,account_id,description,party_type,party_id,currency_code,exchange_rate,debit_foreign,credit_foreign,debit_base,credit_base)
    VALUES(je,n,acc,_desc,CASE WHEN l->>'party_id' IS NOT NULL THEN l->>'party_type' END,(l->>'party_id')::uuid,'YER',1,dr,cr,dr,cr);
    INSERT INTO public.general_ledger(account_code,debit,credit,currency_code,exchange_rate,source_table,source_key,description,source_date,created_by)
    VALUES(l->>'code',dr,cr,'YER',1,_source,_sid,_desc,_date,auth.uid());
  END LOOP;
  IF n=0 THEN DELETE FROM public.journal_entries WHERE id=je; RETURN; END IF;
  UPDATE public.journal_entries SET total_debit_base=td,total_credit_base=tc,total_debit_foreign=td,total_credit_foreign=tc WHERE id=je;
END $$;
REVOKE EXECUTE ON FUNCTION public.auto_journal(text,text,uuid,text,date,text,jsonb) FROM public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.trg_journal_sale() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE tot numeric; paid numeric; cost numeric;
BEGIN
  tot:=coalesce(NEW.total_yer,0);
  paid:=least(tot,coalesce(NEW.paid_amount,0)*coalesce(NEW.exchange_rate_to_yer,1));
  SELECT coalesce(sum((i.quantity+coalesce(i.bonus_qty,0))*coalesce(p.cost,0)),0) INTO cost FROM public.sales_items i JOIN public.products p ON p.id=i.product_id WHERE i.invoice_id=NEW.id;
  PERFORM public.auto_journal('sales','sales_invoice',NEW.id,coalesce(NEW.display_number,NEW.number::text),coalesce(NEW.document_date,NEW.posted_at::date,current_date),'فاتورة بيع '||coalesce(NEW.display_number,NEW.number::text)||coalesce(' - '||NEW.customer_name,''),
    jsonb_build_array(
      jsonb_build_object('code','1000','dr',paid),
      jsonb_build_object('code','1200','dr',tot-paid,'party_type','customer','party_id',NEW.customer_id),
      jsonb_build_object('code','4000','cr',tot),
      jsonb_build_object('code','5000','dr',cost),
      jsonb_build_object('code','1300','cr',cost)));
  RETURN NEW;
END $$;
CREATE TRIGGER journal_on_sale_post AFTER UPDATE OF status ON public.sales_invoices FOR EACH ROW
WHEN (NEW.status='posted' AND OLD.status IS DISTINCT FROM 'posted') EXECUTE FUNCTION public.trg_journal_sale();

CREATE OR REPLACE FUNCTION public.trg_journal_return() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE tot numeric; cost numeric;
BEGIN
  tot:=coalesce(NEW.total_yer,0);
  SELECT coalesce(sum(i.quantity*coalesce(p.cost,0)),0) INTO cost FROM public.sales_return_items i JOIN public.products p ON p.id=i.product_id WHERE i.return_id=NEW.id;
  PERFORM public.auto_journal('sales_return','sales_return',NEW.id,coalesce(NEW.display_number,NEW.number::text),coalesce(NEW.document_date,NEW.posted_at::date,current_date),'مرتجع مبيعات '||coalesce(NEW.display_number,NEW.number::text)||coalesce(' - '||NEW.customer_name,''),
    jsonb_build_array(
      jsonb_build_object('code','4000','dr',tot),
      CASE WHEN NEW.refund_kind='credit' AND NEW.customer_id IS NOT NULL
        THEN jsonb_build_object('code','1200','cr',tot,'party_type','customer','party_id',NEW.customer_id)
        ELSE jsonb_build_object('code','1000','cr',tot) END,
      jsonb_build_object('code','1300','dr',cost),
      jsonb_build_object('code','5000','cr',cost)));
  RETURN NEW;
END $$;
CREATE TRIGGER journal_on_return_post AFTER INSERT OR UPDATE OF status, total_yer ON public.sales_returns FOR EACH ROW
WHEN (NEW.status='posted') EXECUTE FUNCTION public.trg_journal_return();

CREATE OR REPLACE FUNCTION public.trg_journal_voucher() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE amt numeric; other text; pt text; pid uuid;
BEGIN
  amt:=coalesce(NEW.amount,0)*coalesce(NEW.exchange_rate_to_yer,1);
  IF NEW.customer_id IS NOT NULL THEN other:='1200'; pt:='customer'; pid:=NEW.customer_id;
  ELSIF NEW.kind='receipt' THEN other:='4100'; ELSE other:='5100'; END IF;
  PERFORM public.auto_journal(CASE WHEN NEW.kind='receipt' THEN 'receipt' ELSE 'payment' END,'voucher',NEW.id,coalesce(NEW.display_number,NEW.number::text),coalesce(NEW.document_date,NEW.posted_at::date,current_date),
    CASE WHEN NEW.kind='receipt' THEN 'سند قبض ' ELSE 'سند صرف ' END||coalesce(NEW.display_number,NEW.number::text)||coalesce(' - '||NEW.payee,'')||coalesce(' - '||nullif(NEW.notes,''),''),
    CASE WHEN NEW.kind='receipt' THEN jsonb_build_array(jsonb_build_object('code','1000','dr',amt),jsonb_build_object('code',other,'cr',amt,'party_type',pt,'party_id',pid))
    ELSE jsonb_build_array(jsonb_build_object('code',other,'dr',amt,'party_type',pt,'party_id',pid),jsonb_build_object('code','1000','cr',amt)) END);
  RETURN NEW;
END $$;
CREATE TRIGGER journal_on_voucher_post AFTER UPDATE OF status ON public.vouchers FOR EACH ROW
WHEN (NEW.status='posted' AND OLD.status IS DISTINCT FROM 'posted') EXECUTE FUNCTION public.trg_journal_voucher();

CREATE OR REPLACE FUNCTION public.trg_journal_purchase() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  PERFORM public.auto_journal('purchase','purchase_invoice',NEW.id,NEW.number::text,NEW.created_at::date,'فاتورة شراء '||NEW.number||coalesce(' - '||NEW.supplier,''),
    jsonb_build_array(jsonb_build_object('code','1300','dr',coalesce(NEW.total,0)),jsonb_build_object('code','2000','cr',coalesce(NEW.total,0))));
  RETURN NEW;
END $$;
CREATE TRIGGER journal_on_purchase AFTER INSERT OR UPDATE OF total ON public.purchase_invoices FOR EACH ROW
EXECUTE FUNCTION public.trg_journal_purchase();

CREATE OR REPLACE FUNCTION public.trg_journal_expense() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE amt numeric;
BEGIN
  amt:=coalesce(NEW.amount,0)*coalesce(NEW.rate_to_yer,1);
  PERFORM public.auto_journal('expense','general_expense',NEW.id,NEW.number::text,coalesce(NEW.expense_date,current_date),'مصروف '||NEW.number||' - '||coalesce(NEW.description,NEW.category,''),
    jsonb_build_array(jsonb_build_object('code','5100','dr',amt),jsonb_build_object('code','1000','cr',amt)));
  RETURN NEW;
END $$;
CREATE TRIGGER journal_on_expense AFTER INSERT OR UPDATE OF amount ON public.general_expenses FOR EACH ROW
EXECUTE FUNCTION public.trg_journal_expense();

CREATE OR REPLACE FUNCTION public.trg_journal_expense_delete() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  DELETE FROM public.general_ledger WHERE source_table='general_expense' AND source_key=OLD.id;
  DELETE FROM public.journal_lines WHERE journal_entry_id IN (SELECT id FROM public.journal_entries WHERE idempotency_key='general_expense:'||OLD.id);
  DELETE FROM public.journal_entries WHERE idempotency_key='general_expense:'||OLD.id;
  RETURN OLD;
END $$;
CREATE TRIGGER journal_on_expense_delete AFTER DELETE ON public.general_expenses FOR EACH ROW
EXECUTE FUNCTION public.trg_journal_expense_delete();

REVOKE EXECUTE ON FUNCTION public.trg_journal_sale(), public.trg_journal_return(), public.trg_journal_voucher(), public.trg_journal_purchase(), public.trg_journal_expense(), public.trg_journal_expense_delete() FROM public, anon, authenticated;

CREATE TABLE public.customer_legacy_entries(
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_id uuid NOT NULL REFERENCES public.customers(id) ON DELETE CASCADE,
  entry_date date NOT NULL,
  debit_yer numeric NOT NULL DEFAULT 0,
  credit_yer numeric NOT NULL DEFAULT 0,
  description text NOT NULL DEFAULT '',
  legacy_id integer,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX customer_legacy_entries_customer_idx ON public.customer_legacy_entries(customer_id, entry_date);
GRANT SELECT ON public.customer_legacy_entries TO authenticated;
GRANT ALL ON public.customer_legacy_entries TO service_role;
ALTER TABLE public.customer_legacy_entries ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read legacy customer entries" ON public.customer_legacy_entries FOR SELECT TO authenticated
USING (public.employee_can(auth.uid(),'pages','customers'));