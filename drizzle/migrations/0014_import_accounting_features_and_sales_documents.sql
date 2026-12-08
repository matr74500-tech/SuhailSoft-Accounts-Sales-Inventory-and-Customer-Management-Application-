CREATE TABLE IF NOT EXISTS public.budgets(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),fiscal_year_id uuid NOT NULL REFERENCES public.fiscal_years(id) ON DELETE RESTRICT,
 account_id uuid NOT NULL REFERENCES public.accounts(id) ON DELETE RESTRICT,amount numeric(18,4) NOT NULL,
 period_number int CHECK(period_number BETWEEN 1 AND 13),created_at timestamptz NOT NULL DEFAULT now(),UNIQUE(fiscal_year_id,account_id,period_number));
CREATE TABLE IF NOT EXISTS public.fixed_assets(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),code text NOT NULL UNIQUE,name text NOT NULL,account_id uuid REFERENCES public.accounts(id),
 cost numeric(18,4) NOT NULL,accumulated_depreciation numeric(18,4) NOT NULL DEFAULT 0,useful_life_months int NOT NULL,
 purchased_at date NOT NULL,created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.cost_centers(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),code text NOT NULL UNIQUE,name_ar text NOT NULL,name_en text NOT NULL,
 parent_id uuid REFERENCES public.cost_centers(id) ON DELETE RESTRICT,is_active boolean NOT NULL DEFAULT true,created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.projects(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),code text NOT NULL UNIQUE,name_ar text NOT NULL,name_en text NOT NULL,
 start_date date,end_date date,is_active boolean NOT NULL DEFAULT true,created_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE public.journal_lines ADD COLUMN IF NOT EXISTS project_id uuid REFERENCES public.projects(id);
CREATE TABLE IF NOT EXISTS public.recurring_journals(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),name text NOT NULL,description text,frequency text NOT NULL CHECK(frequency IN('daily','weekly','monthly','quarterly','yearly')),
 next_run_date date NOT NULL,end_date date,fiscal_year_id uuid REFERENCES public.fiscal_years(id) ON DELETE SET NULL,
 fiscal_period_id uuid REFERENCES public.fiscal_periods(id) ON DELETE SET NULL,entry_type text NOT NULL DEFAULT 'manual',
 currency_code text NOT NULL DEFAULT 'YER',exchange_rate numeric(18,8) NOT NULL DEFAULT 1,status text NOT NULL DEFAULT 'active' CHECK(status IN('active','paused','completed')),
 created_by uuid,created_at timestamptz NOT NULL DEFAULT now(),updated_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.recurring_journal_lines(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),recurring_journal_id uuid NOT NULL REFERENCES public.recurring_journals(id) ON DELETE CASCADE,
 line_no int NOT NULL CHECK(line_no>=1),account_id uuid NOT NULL REFERENCES public.accounts(id) ON DELETE RESTRICT,
 description text,party_type text CHECK(party_type IN('customer','supplier','employee')),party_id uuid,
 cost_center_id uuid REFERENCES public.cost_centers(id),project_id uuid REFERENCES public.projects(id),
 debit_base numeric(18,4) NOT NULL DEFAULT 0 CHECK(debit_base>=0),credit_base numeric(18,4) NOT NULL DEFAULT 0 CHECK(credit_base>=0),
 created_at timestamptz NOT NULL DEFAULT now(),UNIQUE(recurring_journal_id,line_no));
CREATE TABLE IF NOT EXISTS public.tax_codes(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),code text NOT NULL UNIQUE,name_ar text NOT NULL,name_en text NOT NULL,
 rate numeric(5,2) NOT NULL,type text NOT NULL CHECK(type IN('vat','withholding','custom')),is_active boolean NOT NULL DEFAULT true,
 account_id uuid REFERENCES public.accounts(id) ON DELETE SET NULL,created_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.vat_returns(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),fiscal_year_id uuid NOT NULL REFERENCES public.fiscal_years(id) ON DELETE RESTRICT,
 fiscal_period_id uuid NOT NULL REFERENCES public.fiscal_periods(id) ON DELETE RESTRICT,period_from date NOT NULL,period_to date NOT NULL,
 sales_vatable numeric(18,4) NOT NULL DEFAULT 0,sales_exempt numeric(18,4) NOT NULL DEFAULT 0,output_tax numeric(18,4) NOT NULL DEFAULT 0,
 purchases_vatable numeric(18,4) NOT NULL DEFAULT 0,input_tax numeric(18,4) NOT NULL DEFAULT 0,net_tax_due numeric(18,4) NOT NULL DEFAULT 0,
 status text NOT NULL DEFAULT 'draft' CHECK(status IN('draft','filed','paid')),filed_at timestamptz,filed_by uuid,created_at timestamptz NOT NULL DEFAULT now());
ALTER TABLE public.exchange_rates ADD COLUMN IF NOT EXISTS from_currency text,ADD COLUMN IF NOT EXISTS to_currency text DEFAULT 'YER',
 ADD COLUMN IF NOT EXISTS rate numeric(18,8),ADD COLUMN IF NOT EXISTS rate_date date,ADD COLUMN IF NOT EXISTS source text;
CREATE UNIQUE INDEX IF NOT EXISTS exchange_rates_accounting_unique ON public.exchange_rates(from_currency,to_currency,rate_date) WHERE from_currency IS NOT NULL AND rate_date IS NOT NULL;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.budgets,public.fixed_assets,public.cost_centers,public.projects,public.recurring_journals,public.recurring_journal_lines,public.tax_codes,public.vat_returns TO authenticated;
GRANT ALL ON public.budgets,public.fixed_assets,public.cost_centers,public.projects,public.recurring_journals,public.recurring_journal_lines,public.tax_codes,public.vat_returns TO service_role;
DO $$ DECLARE t text; BEGIN
 FOREACH t IN ARRAY ARRAY['budgets','fixed_assets','cost_centers','projects','recurring_journals','recurring_journal_lines','tax_codes','vat_returns'] LOOP
  EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY',t);
  EXECUTE format('CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING(true)','read '||t,t);
  EXECUTE format('CREATE POLICY %I ON public.%I FOR ALL TO authenticated USING(public.has_role((select auth.uid()),''admin'')) WITH CHECK(public.has_role((select auth.uid()),''admin''))','admin manage '||t,t);
 END LOOP;
END $$;
INSERT INTO public.tax_codes(code,name_ar,name_en,rate,type,account_id)
SELECT * FROM (VALUES('VAT15','ضريبة القيمة المضافة 15%','VAT 15%',15.00,'vat',NULL::uuid),('WHT5','ضريبة الاستقطاع 5%','WHT 5%',5.00,'withholding',NULL::uuid),('WHT10','ضريبة الاستقطاع 10%','WHT 10%',10.00,'withholding',NULL::uuid)) AS v(code,name_ar,name_en,rate,type,account_id)
WHERE NOT EXISTS(SELECT 1 FROM public.tax_codes WHERE code=v.code);
CREATE OR REPLACE VIEW public.v_budget_vs_actual AS
SELECT b.fiscal_year_id,b.account_id,a.code,a.name_ar,b.period_number,b.amount AS budget_amount,
 coalesce(sum(jl.debit_base)-sum(jl.credit_base),0) AS actual_amount,b.amount-coalesce(sum(jl.debit_base)-sum(jl.credit_base),0) AS variance
FROM public.budgets b JOIN public.accounts a ON a.id=b.account_id
LEFT JOIN public.journal_lines jl ON jl.account_id=b.account_id
LEFT JOIN public.journal_entries je ON je.id=jl.journal_entry_id AND je.status='posted'
LEFT JOIN public.fiscal_periods fp ON fp.id=je.fiscal_period_id AND fp.fiscal_year_id=b.fiscal_year_id AND(b.period_number IS NULL OR fp.period_number=b.period_number)
WHERE je.fiscal_year_id=b.fiscal_year_id GROUP BY b.fiscal_year_id,b.account_id,a.code,a.name_ar,b.period_number,b.amount;
GRANT SELECT ON public.v_budget_vs_actual TO authenticated;
GRANT ALL ON public.v_budget_vs_actual TO service_role;

ALTER TABLE public.customers ADD COLUMN IF NOT EXISTS operation_id uuid UNIQUE;
CREATE INDEX IF NOT EXISTS customers_operation_id_idx ON public.customers(operation_id);
CREATE OR REPLACE FUNCTION public.save_customer_offline(
 _operation_id uuid,_id uuid,_name text,_code text,_phone text,_secondary_phone text,_address text,
 _customer_type text,_credit_limit_yer numeric,_inactive_alert_enabled boolean
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE result uuid;
BEGIN
  SELECT id INTO result FROM public.customers WHERE operation_id=_operation_id;
  IF result IS NOT NULL THEN RETURN result; END IF;
  PERFORM pg_advisory_xact_lock(hashtext('save_customer:'||_operation_id::text));
  SELECT id INTO result FROM public.customers WHERE operation_id=_operation_id;
  IF result IS NOT NULL THEN RETURN result; END IF;
  result:=public.save_customer(_id,_name,_phone,_secondary_phone,_address,_customer_type,_credit_limit_yer,_inactive_alert_enabled,_code);
  UPDATE public.customers SET operation_id=_operation_id WHERE id=result;
  INSERT INTO public.offline_operation_receipts(operation_id,operation_kind,user_id) VALUES(_operation_id,'save_customer_offline',auth.uid()) ON CONFLICT(operation_id) DO NOTHING;
  RETURN result;
END $$;
REVOKE ALL ON FUNCTION public.save_customer_offline(uuid,uuid,text,text,text,text,text,text,numeric,boolean) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_customer_offline(uuid,uuid,text,text,text,text,text,text,numeric,boolean) TO authenticated;

ALTER TABLE public.customers ADD COLUMN email text NOT NULL DEFAULT '', ADD COLUMN tax_number text NOT NULL DEFAULT '', ADD COLUMN commercial_register text NOT NULL DEFAULT '', ADD COLUMN notes text NOT NULL DEFAULT '', ADD COLUMN sales_rep_id uuid REFERENCES public.sales_representatives(id);
CREATE INDEX customers_sales_rep_id_idx ON public.customers(sales_rep_id);
ALTER TABLE public.sales_invoices ADD COLUMN invoice_date date DEFAULT CURRENT_DATE, ADD COLUMN due_date date;
CREATE TABLE public.delivery_notes (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), number bigint GENERATED BY DEFAULT AS IDENTITY UNIQUE, created_at timestamptz NOT NULL DEFAULT now(), customer_id uuid REFERENCES public.customers(id), customer_name text NOT NULL DEFAULT '', warehouse_id uuid NOT NULL REFERENCES public.warehouses(id), currency_code text NOT NULL DEFAULT 'YER', exchange_rate_to_yer numeric NOT NULL DEFAULT 1, subtotal_yer numeric NOT NULL DEFAULT 0, total_qty numeric NOT NULL DEFAULT 0, status text NOT NULL DEFAULT 'draft', notes text NOT NULL DEFAULT '', delivery_date date DEFAULT CURRENT_DATE, driver_name text NOT NULL DEFAULT '', vehicle_no text NOT NULL DEFAULT '', delivery_address text NOT NULL DEFAULT '', sales_rep_id uuid REFERENCES public.sales_representatives(id), source_invoice_id uuid REFERENCES public.sales_invoices(id));
GRANT SELECT,INSERT,UPDATE,DELETE ON public.delivery_notes TO authenticated; GRANT ALL ON public.delivery_notes TO service_role;
ALTER TABLE public.delivery_notes ENABLE ROW LEVEL SECURITY;
CREATE TABLE public.delivery_note_items (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), delivery_id uuid NOT NULL REFERENCES public.delivery_notes(id) ON DELETE CASCADE, product_id uuid NOT NULL REFERENCES public.products(id), quantity numeric NOT NULL, unit_price_yer numeric NOT NULL DEFAULT 0, price_tier text NOT NULL DEFAULT 'price', total_yer numeric NOT NULL DEFAULT 0);
GRANT SELECT,INSERT,UPDATE,DELETE ON public.delivery_note_items TO authenticated; GRANT ALL ON public.delivery_note_items TO service_role;
ALTER TABLE public.delivery_note_items ENABLE ROW LEVEL SECURITY;
CREATE TABLE public.sales_orders (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), number bigint GENERATED BY DEFAULT AS IDENTITY UNIQUE, created_at timestamptz NOT NULL DEFAULT now(), customer_id uuid REFERENCES public.customers(id), customer_name text NOT NULL DEFAULT '', warehouse_id uuid NOT NULL REFERENCES public.warehouses(id), currency_code text NOT NULL DEFAULT 'YER', exchange_rate_to_yer numeric NOT NULL DEFAULT 1, subtotal_yer numeric NOT NULL DEFAULT 0, discount_yer numeric NOT NULL DEFAULT 0, tax_yer numeric NOT NULL DEFAULT 0, total_yer numeric NOT NULL DEFAULT 0, status text NOT NULL DEFAULT 'draft', notes text NOT NULL DEFAULT '', terms text NOT NULL DEFAULT '', order_date date DEFAULT CURRENT_DATE, delivery_date date, sales_rep_id uuid REFERENCES public.sales_representatives(id));
GRANT SELECT,INSERT,UPDATE,DELETE ON public.sales_orders TO authenticated; GRANT ALL ON public.sales_orders TO service_role;
ALTER TABLE public.sales_orders ENABLE ROW LEVEL SECURITY;
CREATE TABLE public.sales_order_items (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), order_id uuid NOT NULL REFERENCES public.sales_orders(id) ON DELETE CASCADE, product_id uuid NOT NULL REFERENCES public.products(id), quantity numeric NOT NULL, unit_price_yer numeric NOT NULL DEFAULT 0, price_tier text NOT NULL DEFAULT 'price', total_yer numeric NOT NULL DEFAULT 0);
GRANT SELECT,INSERT,UPDATE,DELETE ON public.sales_order_items TO authenticated; GRANT ALL ON public.sales_order_items TO service_role;
ALTER TABLE public.sales_order_items ENABLE ROW LEVEL SECURITY;
CREATE TABLE public.quotations (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), number bigint GENERATED BY DEFAULT AS IDENTITY UNIQUE, created_at timestamptz NOT NULL DEFAULT now(), customer_id uuid REFERENCES public.customers(id), customer_name text NOT NULL DEFAULT '', warehouse_id uuid NOT NULL REFERENCES public.warehouses(id), currency_code text NOT NULL DEFAULT 'YER', exchange_rate_to_yer numeric NOT NULL DEFAULT 1, subtotal_yer numeric NOT NULL DEFAULT 0, discount_yer numeric NOT NULL DEFAULT 0, tax_yer numeric NOT NULL DEFAULT 0, total_yer numeric NOT NULL DEFAULT 0, status text NOT NULL DEFAULT 'draft', notes text NOT NULL DEFAULT '', terms text NOT NULL DEFAULT '', quotation_date date DEFAULT CURRENT_DATE, valid_until date, sales_rep_id uuid REFERENCES public.sales_representatives(id));
GRANT SELECT,INSERT,UPDATE,DELETE ON public.quotations TO authenticated; GRANT ALL ON public.quotations TO service_role;
ALTER TABLE public.quotations ENABLE ROW LEVEL SECURITY;
CREATE TABLE public.quotation_items (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), quotation_id uuid NOT NULL REFERENCES public.quotations(id) ON DELETE CASCADE, product_id uuid NOT NULL REFERENCES public.products(id), quantity numeric NOT NULL, unit_price_yer numeric NOT NULL DEFAULT 0, price_tier text NOT NULL DEFAULT 'price', total_yer numeric NOT NULL DEFAULT 0);
GRANT SELECT,INSERT,UPDATE,DELETE ON public.quotation_items TO authenticated; GRANT ALL ON public.quotation_items TO service_role;
ALTER TABLE public.quotation_items ENABLE ROW LEVEL SECURITY;
GRANT USAGE,SELECT ON SEQUENCE public.delivery_notes_number_seq, public.sales_orders_number_seq, public.quotations_number_seq TO authenticated,service_role;
DO $$ DECLARE t text; fk record; BEGIN
FOREACH t IN ARRAY ARRAY['delivery_notes','delivery_note_items','sales_orders','sales_order_items','quotations','quotation_items'] LOOP
EXECUTE format('CREATE POLICY sales_read ON public.%I FOR SELECT TO authenticated USING ((select public.employee_can((select auth.uid()), ''pages'', ''sales'')))', t);
EXECUTE format('CREATE POLICY sales_create ON public.%I FOR INSERT TO authenticated WITH CHECK ((select public.employee_can((select auth.uid()), ''actions'', ''sales.draft'')))', t);
EXECUTE format('CREATE POLICY sales_edit ON public.%I FOR UPDATE TO authenticated USING ((select public.employee_can((select auth.uid()), ''actions'', ''sales.draft''))) WITH CHECK ((select public.employee_can((select auth.uid()), ''actions'', ''sales.draft'')))', t);
EXECUTE format('CREATE POLICY sales_delete ON public.%I FOR DELETE TO authenticated USING ((select public.has_role((select auth.uid()), ''admin'')))', t);
FOR fk IN SELECT a.attname FROM pg_constraint c JOIN pg_attribute a ON a.attrelid=c.conrelid AND a.attnum=ANY(c.conkey) WHERE c.contype='f' AND c.conrelid=format('public.%I',t)::regclass LOOP
EXECUTE format('CREATE INDEX %I ON public.%I (%I)', t || '_' || fk.attname || '_idx', t, fk.attname);
END LOOP;
END LOOP; END $$;

ALTER TABLE public.sales_invoices ADD COLUMN reference_no text NOT NULL DEFAULT '', ADD COLUMN sales_rep_id uuid REFERENCES public.sales_representatives(id);
CREATE INDEX sales_invoices_sales_rep_id_idx ON public.sales_invoices(sales_rep_id);
ALTER TABLE public.sales_returns ADD COLUMN reference_no text NOT NULL DEFAULT '', ADD COLUMN sales_rep_id uuid REFERENCES public.sales_representatives(id), ADD COLUMN invoice_date date DEFAULT CURRENT_DATE, ADD COLUMN due_date date, ADD COLUMN discount_yer numeric NOT NULL DEFAULT 0, ADD COLUMN tax_yer numeric NOT NULL DEFAULT 0, ADD COLUMN paid_amount numeric NOT NULL DEFAULT 0;
CREATE INDEX sales_returns_sales_rep_id_idx ON public.sales_returns(sales_rep_id);
ALTER TABLE public.sales_return_items ADD COLUMN price_tier text NOT NULL DEFAULT 'price', ADD COLUMN original_invoice_id uuid REFERENCES public.sales_invoices(id), ADD COLUMN original_line_id uuid REFERENCES public.sales_items(id);
CREATE INDEX sales_return_items_original_invoice_id_idx ON public.sales_return_items(original_invoice_id);
CREATE INDEX sales_return_items_original_line_id_idx ON public.sales_return_items(original_line_id);

CREATE OR REPLACE FUNCTION public.save_customer_offline(_operation_id uuid,_id uuid,_name text,_code text,_phone text,_secondary_phone text,_address text,_customer_type text,_credit_limit_yer numeric,_inactive_alert_enabled boolean) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE result uuid;
BEGIN
IF NOT public.employee_can(auth.uid(),'pages','customers') OR NOT public.employee_can(auth.uid(),'actions','customers.manage') THEN RAISE EXCEPTION 'غير مصرح بإدارة العملاء'; END IF;
IF _operation_id IS NULL OR _id IS NULL OR nullif(btrim(_name),'') IS NULL OR _customer_type NOT IN ('cash','credit','wholesale') OR _credit_limit_yer IS NULL OR _credit_limit_yer < 0 THEN RAISE EXCEPTION 'بيانات العميل غير صالحة'; END IF;
PERFORM pg_advisory_xact_lock(hashtext('save_customer:'||_operation_id::text));
SELECT id INTO result FROM public.customers WHERE operation_id=_operation_id;
IF result IS NOT NULL THEN RETURN result; END IF;
IF EXISTS(SELECT 1 FROM public.customers WHERE id=_id) THEN
 IF NOT EXISTS(SELECT 1 FROM public.customers WHERE id=_id AND active) THEN RAISE EXCEPTION 'العميل غير موجود أو غير نشط'; END IF;
 UPDATE public.customers SET name=btrim(_name),phone=btrim(coalesce(_phone,'')),secondary_phone=btrim(coalesce(_secondary_phone,'')),address=btrim(coalesce(_address,'')),customer_type=_customer_type,credit_limit_yer=_credit_limit_yer,inactive_alert_enabled=coalesce(_inactive_alert_enabled,true),code=coalesce(nullif(btrim(_code),''),code),operation_id=_operation_id,updated_at=now() WHERE id=_id RETURNING id INTO result;
ELSE
 INSERT INTO public.customers(id,name,phone,secondary_phone,address,customer_type,credit_limit_yer,inactive_alert_enabled,code,operation_id) VALUES(_id,btrim(_name),btrim(coalesce(_phone,'')),btrim(coalesce(_secondary_phone,'')),btrim(coalesce(_address,'')),_customer_type,_credit_limit_yer,coalesce(_inactive_alert_enabled,true),nullif(btrim(_code),''),_operation_id) RETURNING id INTO result;
END IF;
INSERT INTO public.offline_operation_receipts(operation_id,operation_kind,user_id) VALUES(_operation_id,'save_customer_offline',auth.uid()) ON CONFLICT(operation_id) DO NOTHING;
RETURN result;
END $$;
REVOKE ALL ON FUNCTION public.save_customer_offline(uuid,uuid,text,text,text,text,text,text,numeric,boolean) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_customer_offline(uuid,uuid,text,text,text,text,text,text,numeric,boolean) TO authenticated;