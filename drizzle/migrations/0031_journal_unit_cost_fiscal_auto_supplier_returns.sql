CREATE OR REPLACE FUNCTION public.journal_unit_cost(_product uuid, _unit text)
RETURNS numeric LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
  SELECT coalesce((SELECT u.factor FROM public.product_units u WHERE u.product_id=_product AND u.unit_name=_unit AND u.factor>0 LIMIT 1),1)
       * coalesce(nullif((SELECT p.cost FROM public.products p WHERE p.id=_product),0),
                  (SELECT pi.cost FROM public.purchase_items pi WHERE pi.product_id=_product AND pi.cost>0 ORDER BY pi.ctid DESC LIMIT 1),0)
$$;
REVOKE EXECUTE ON FUNCTION public.journal_unit_cost(uuid,text) FROM public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.ensure_fiscal_period(_date date)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE y int:=extract(year FROM _date)::int; fy uuid; m int;
BEGIN
  IF EXISTS(SELECT 1 FROM public.fiscal_periods WHERE _date BETWEEN start_date AND end_date) THEN RETURN; END IF;
  SELECT id INTO fy FROM public.fiscal_years WHERE _date BETWEEN start_date AND end_date LIMIT 1;
  IF fy IS NULL THEN
    INSERT INTO public.fiscal_years(code,name,start_date,end_date,status,is_current)
    VALUES('FY'||y,'Fiscal Year '||y,make_date(y,1,1),make_date(y,12,31),'open',false)
    ON CONFLICT DO NOTHING RETURNING id INTO fy;
    IF fy IS NULL THEN RETURN; END IF;
  END IF;
  FOR m IN 1..12 LOOP
    INSERT INTO public.fiscal_periods(fiscal_year_id,period_number,name,start_date,end_date,status)
    VALUES(fy,m,to_char(make_date(y,m,1),'Month')||' '||y,make_date(y,m,1),(make_date(y,m,1)+interval '1 month - 1 day')::date,'open')
    ON CONFLICT DO NOTHING;
  END LOOP;
END $$;
REVOKE EXECUTE ON FUNCTION public.ensure_fiscal_period(date) FROM public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.auto_journal(_type text, _source text, _sid uuid, _num text, _date date, _desc text, _lines jsonb)
 RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE per record; je uuid; l jsonb; n int:=0; acc uuid; dr numeric; cr numeric; td numeric:=0; tc numeric:=0;
BEGIN
  DELETE FROM public.general_ledger WHERE source_table=_source AND source_key=_sid;
  DELETE FROM public.journal_lines WHERE journal_entry_id IN (SELECT id FROM public.journal_entries WHERE idempotency_key=_source||':'||_sid);
  DELETE FROM public.journal_entries WHERE idempotency_key=_source||':'||_sid;
  IF jsonb_array_length(coalesce(_lines,'[]'::jsonb))=0 THEN RETURN; END IF;
  PERFORM public.ensure_fiscal_period(_date);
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
END $function$;

CREATE OR REPLACE FUNCTION public.trg_journal_sale()
 RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE tot numeric; paid numeric; cost numeric;
BEGIN
  tot:=coalesce(NEW.total_yer,0);
  paid:=least(tot,coalesce(NEW.paid_amount,0)*coalesce(NEW.exchange_rate_to_yer,1));
  SELECT coalesce(sum((i.quantity+coalesce(i.bonus_qty,0))*public.journal_unit_cost(i.product_id,i.unit_name)),0) INTO cost FROM public.sales_items i WHERE i.invoice_id=NEW.id;
  PERFORM public.auto_journal('sales','sales_invoice',NEW.id,coalesce(NEW.display_number,NEW.number::text),coalesce(NEW.document_date,NEW.posted_at::date,current_date),'فاتورة بيع '||coalesce(NEW.display_number,NEW.number::text)||coalesce(' - '||NEW.customer_name,''),
    jsonb_build_array(
      jsonb_build_object('code','1000','dr',paid),
      jsonb_build_object('code','1200','dr',tot-paid,'party_type','customer','party_id',NEW.customer_id),
      jsonb_build_object('code','4000','cr',tot),
      jsonb_build_object('code','5000','dr',cost),
      jsonb_build_object('code','1300','cr',cost)));
  RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION public.trg_journal_return()
 RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE tot numeric; cost numeric;
BEGIN
  tot:=coalesce(NEW.total_yer,0);
  SELECT coalesce(sum(i.quantity*public.journal_unit_cost(i.product_id,si.unit_name)),0) INTO cost
  FROM public.sales_return_items i LEFT JOIN public.sales_items si ON si.id=i.original_line_id WHERE i.return_id=NEW.id;
  PERFORM public.auto_journal('sales_return','sales_return',NEW.id,coalesce(NEW.display_number,NEW.number::text),coalesce(NEW.document_date,NEW.posted_at::date,current_date),'مرتجع مبيعات '||coalesce(NEW.display_number,NEW.number::text)||coalesce(' - '||NEW.customer_name,''),
    jsonb_build_array(
      jsonb_build_object('code','4000','dr',tot),
      CASE WHEN NEW.refund_kind='credit' AND NEW.customer_id IS NOT NULL
        THEN jsonb_build_object('code','1200','cr',tot,'party_type','customer','party_id',NEW.customer_id)
        ELSE jsonb_build_object('code','1000','cr',tot) END,
      jsonb_build_object('code','1300','dr',cost),
      jsonb_build_object('code','5000','cr',cost)));
  RETURN NEW;
END $function$;

CREATE OR REPLACE FUNCTION public.trg_journal_supplier_return()
 RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE tot numeric;
BEGIN
  IF NEW.status<>'posted' THEN
    PERFORM public.auto_journal('supplier_return','supplier_return',NEW.id,NEW.number::text,current_date,'',  '[]'::jsonb);
    RETURN NEW;
  END IF;
  tot:=coalesce(nullif(NEW.total_cost,0),(SELECT sum(quantity*unit_cost) FROM public.supplier_return_items WHERE supplier_return_id=NEW.id),0);
  PERFORM public.auto_journal('supplier_return','supplier_return',NEW.id,NEW.number::text,coalesce(NEW.created_at::date,current_date),'مرتجع مورد '||NEW.number,
    jsonb_build_array(
      jsonb_build_object('code','2000','dr',tot,'party_type','supplier','party_id',NEW.supplier_id),
      jsonb_build_object('code','1300','cr',tot)));
  RETURN NEW;
END $function$;

DROP TRIGGER IF EXISTS journal_on_supplier_return ON public.supplier_returns;
CREATE TRIGGER journal_on_supplier_return AFTER INSERT OR UPDATE OF status,total_cost ON public.supplier_returns
FOR EACH ROW EXECUTE FUNCTION public.trg_journal_supplier_return();