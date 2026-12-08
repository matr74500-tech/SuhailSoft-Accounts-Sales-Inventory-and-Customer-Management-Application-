CREATE TABLE IF NOT EXISTS public.fiscal_years (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), code text NOT NULL UNIQUE, name text NOT NULL UNIQUE,
  start_date date NOT NULL, end_date date NOT NULL, status text NOT NULL DEFAULT 'open' CHECK (status IN ('open','closed')),
  is_current boolean NOT NULL DEFAULT false, closing_entry_id uuid, closed_at timestamptz, closed_by uuid, notes text,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(), CHECK (end_date >= start_date)
);
CREATE TABLE IF NOT EXISTS public.fiscal_periods (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), fiscal_year_id uuid NOT NULL REFERENCES public.fiscal_years(id) ON DELETE RESTRICT,
  period_number int NOT NULL CHECK (period_number BETWEEN 1 AND 13), name text NOT NULL, start_date date NOT NULL, end_date date NOT NULL,
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open','temporarily_closed','permanently_closed')),
  closed_at timestamptz, closed_by uuid, reopened_at timestamptz, reopened_by uuid, reopen_reason text, notes text,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (fiscal_year_id, period_number), CHECK (end_date >= start_date)
);
CREATE INDEX IF NOT EXISTS idx_fiscal_periods_year_dates ON public.fiscal_periods(fiscal_year_id,start_date,end_date);
CREATE TABLE IF NOT EXISTS public.accounts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), code text NOT NULL UNIQUE, name_ar text NOT NULL, name_en text NOT NULL,
  parent_id uuid REFERENCES public.accounts(id) ON DELETE RESTRICT, level int NOT NULL DEFAULT 1 CHECK (level>=1),
  account_type text NOT NULL CHECK (account_type IN ('asset','liability','equity','revenue','expense')), sub_type text,
  normal_balance text NOT NULL CHECK (normal_balance IN ('debit','credit')), is_group boolean NOT NULL DEFAULT false,
  is_active boolean NOT NULL DEFAULT true, is_system boolean NOT NULL DEFAULT false, requires_party boolean NOT NULL DEFAULT false,
  allowed_party_type text CHECK (allowed_party_type IN ('customer','supplier','employee','any')),
  requires_cost_center boolean NOT NULL DEFAULT false, currency_code text NOT NULL DEFAULT 'ALL', sort_order int NOT NULL DEFAULT 0,
  notes text, created_by uuid, created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(), CHECK (id<>parent_id)
);
CREATE INDEX IF NOT EXISTS idx_accounts_parent ON public.accounts(parent_id);
CREATE INDEX IF NOT EXISTS idx_accounts_type_active ON public.accounts(account_type,is_active,is_group);
GRANT SELECT,INSERT,UPDATE,DELETE ON public.fiscal_years,public.fiscal_periods,public.accounts TO authenticated;
GRANT ALL ON public.fiscal_years,public.fiscal_periods,public.accounts TO service_role;
ALTER TABLE public.fiscal_years ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.fiscal_periods ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.accounts ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read fiscal years" ON public.fiscal_years FOR SELECT TO authenticated USING(true);
CREATE POLICY "admin manage fiscal years" ON public.fiscal_years FOR ALL TO authenticated USING(public.has_role((select auth.uid()),'admin')) WITH CHECK(public.has_role((select auth.uid()),'admin'));
CREATE POLICY "read fiscal periods" ON public.fiscal_periods FOR SELECT TO authenticated USING(true);
CREATE POLICY "admin manage fiscal periods" ON public.fiscal_periods FOR ALL TO authenticated USING(public.has_role((select auth.uid()),'admin')) WITH CHECK(public.has_role((select auth.uid()),'admin'));
CREATE POLICY "read accounts" ON public.accounts FOR SELECT TO authenticated USING(true);
CREATE POLICY "admin manage accounts" ON public.accounts FOR ALL TO authenticated USING(public.has_role((select auth.uid()),'admin')) WITH CHECK(public.has_role((select auth.uid()),'admin'));
INSERT INTO public.accounts(code,name_ar,name_en,account_type,normal_balance,is_group)
SELECT * FROM (VALUES('1000','الصندوق','Cash','asset','debit',false),('1100','البنك','Bank','asset','debit',false),('1200','العملاء','Accounts Receivable','asset','debit',false),('1300','المخزون','Inventory','asset','debit',false),('2000','الموردون','Accounts Payable','liability','credit',false),('4000','المبيعات','Sales Revenue','revenue','credit',false),('5000','تكلفة المبيعات','Cost of Goods Sold','expense','debit',false)) AS v(code,name_ar,name_en,account_type,normal_balance,is_group)
WHERE NOT EXISTS(SELECT 1 FROM public.accounts);
INSERT INTO public.fiscal_years(code,name,start_date,end_date,status,is_current)
SELECT 'FY2026','Fiscal Year 2026','2026-01-01','2026-12-31','open',true WHERE NOT EXISTS(SELECT 1 FROM public.fiscal_years);
INSERT INTO public.fiscal_periods(fiscal_year_id,period_number,name,start_date,end_date,status)
SELECT fy.id,m.n,to_char(make_date(2026,m.n,1),'Month'),make_date(2026,m.n,1),(make_date(2026,m.n,1)+interval '1 month'-interval '1 day')::date,'open'
FROM public.fiscal_years fy CROSS JOIN generate_series(1,12) AS m(n)
WHERE fy.is_current=true AND NOT EXISTS(SELECT 1 FROM public.fiscal_periods WHERE fiscal_year_id=fy.id);

CREATE TABLE IF NOT EXISTS public.journal_entry_sequences(fiscal_year_id uuid PRIMARY KEY REFERENCES public.fiscal_years(id) ON DELETE RESTRICT,prefix text NOT NULL DEFAULT 'JV-',last_number bigint NOT NULL DEFAULT 0 CHECK(last_number>=0),updated_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.journal_entries(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),fiscal_year_id uuid NOT NULL REFERENCES public.fiscal_years(id) ON DELETE RESTRICT,
 fiscal_period_id uuid NOT NULL REFERENCES public.fiscal_periods(id) ON DELETE RESTRICT,entry_number text,entry_date date NOT NULL,
 entry_type text NOT NULL CHECK(entry_type IN('manual','sales','purchase','sales_return','purchase_return','receipt','payment','expense','cash_movement','stock_transfer','stock_adjustment','commission','fx_revaluation','depreciation','opening','closing','reversal')),
 source_type text,source_id uuid,source_number text,description text NOT NULL,reference_no text,status text NOT NULL DEFAULT 'draft' CHECK(status IN('draft','posted','reversed')),
 currency_code text NOT NULL,exchange_rate numeric(18,8) NOT NULL DEFAULT 1 CHECK(exchange_rate>=0.00000001),
 total_debit_base numeric(18,4) NOT NULL DEFAULT 0 CHECK(total_debit_base>=0),total_credit_base numeric(18,4) NOT NULL DEFAULT 0 CHECK(total_credit_base>=0),
 total_debit_foreign numeric(18,4) NOT NULL DEFAULT 0 CHECK(total_debit_foreign>=0),total_credit_foreign numeric(18,4) NOT NULL DEFAULT 0 CHECK(total_credit_foreign>=0),
 reversal_of_id uuid UNIQUE REFERENCES public.journal_entries(id) ON DELETE RESTRICT,reversed_by_id uuid UNIQUE REFERENCES public.journal_entries(id) ON DELETE RESTRICT,
 reversal_reason text,idempotency_key text UNIQUE,requires_second_approval boolean NOT NULL DEFAULT false,approved_by uuid,approved_at timestamptz,
 created_by uuid,created_at timestamptz NOT NULL DEFAULT now(),posted_by uuid,posted_at timestamptz,updated_at timestamptz NOT NULL DEFAULT now(),UNIQUE(fiscal_year_id,entry_number));
CREATE INDEX IF NOT EXISTS idx_journal_entries_date ON public.journal_entries(entry_date);
CREATE INDEX IF NOT EXISTS idx_journal_entries_status ON public.journal_entries(status,fiscal_period_id);
CREATE INDEX IF NOT EXISTS idx_journal_entries_source ON public.journal_entries(source_type,source_id) WHERE source_id IS NOT NULL;
CREATE TABLE IF NOT EXISTS public.journal_lines(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),journal_entry_id uuid NOT NULL REFERENCES public.journal_entries(id) ON DELETE CASCADE,
 line_no int NOT NULL CHECK(line_no>=1),account_id uuid NOT NULL REFERENCES public.accounts(id) ON DELETE RESTRICT,
 description text,party_type text CHECK(party_type IN('customer','supplier','employee')),party_id uuid,cost_center_id uuid,branch_id uuid,
 currency_code text,exchange_rate numeric(18,8) CHECK(exchange_rate IS NULL OR exchange_rate>=0.00000001),
 debit_foreign numeric(18,4) NOT NULL DEFAULT 0 CHECK(debit_foreign>=0),credit_foreign numeric(18,4) NOT NULL DEFAULT 0 CHECK(credit_foreign>=0),
 debit_base numeric(18,4) NOT NULL DEFAULT 0 CHECK(debit_base>=0),credit_base numeric(18,4) NOT NULL DEFAULT 0 CHECK(credit_base>=0),
 created_at timestamptz NOT NULL DEFAULT now(),UNIQUE(journal_entry_id,line_no),
 CHECK((debit_base>=0.0001 AND credit_base=0 AND debit_foreign>=0 AND credit_foreign=0) OR(credit_base>=0.0001 AND debit_base=0 AND credit_foreign>=0 AND debit_foreign=0)),
 CHECK((party_type IS NULL AND party_id IS NULL) OR(party_type IS NOT NULL AND party_id IS NOT NULL)));
CREATE INDEX IF NOT EXISTS idx_journal_lines_entry ON public.journal_lines(journal_entry_id);
CREATE INDEX IF NOT EXISTS idx_journal_lines_account ON public.journal_lines(account_id);
CREATE INDEX IF NOT EXISTS idx_journal_lines_party ON public.journal_lines(party_type,party_id) WHERE party_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_journal_lines_cost_center ON public.journal_lines(cost_center_id) WHERE cost_center_id IS NOT NULL;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.journal_entry_sequences,public.journal_entries,public.journal_lines TO authenticated;
GRANT ALL ON public.journal_entry_sequences,public.journal_entries,public.journal_lines TO service_role;
ALTER TABLE public.journal_entry_sequences ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.journal_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.journal_lines ENABLE ROW LEVEL SECURITY;
CREATE POLICY "admin manage journal sequences" ON public.journal_entry_sequences FOR ALL TO authenticated USING(public.has_role((select auth.uid()),'admin')) WITH CHECK(public.has_role((select auth.uid()),'admin'));
CREATE POLICY "read journal entries" ON public.journal_entries FOR SELECT TO authenticated USING(true);
CREATE POLICY "admin manage journal entries" ON public.journal_entries FOR ALL TO authenticated USING(public.has_role((select auth.uid()),'admin')) WITH CHECK(public.has_role((select auth.uid()),'admin'));
CREATE POLICY "read journal lines" ON public.journal_lines FOR SELECT TO authenticated USING(true);
CREATE POLICY "admin manage journal lines" ON public.journal_lines FOR ALL TO authenticated USING(public.has_role((select auth.uid()),'admin')) WITH CHECK(public.has_role((select auth.uid()),'admin'));

CREATE TABLE IF NOT EXISTS public.audit_log(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),actor_id uuid,action text NOT NULL,table_name text NOT NULL,record_id uuid,reason text,
 old_data jsonb,new_data jsonb,ip_address inet,user_agent text,created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS idx_audit_log_table_record ON public.audit_log(table_name,record_id,created_at DESC);
GRANT SELECT,INSERT ON public.audit_log TO authenticated;
GRANT ALL ON public.audit_log TO service_role;
ALTER TABLE public.audit_log ENABLE ROW LEVEL SECURITY;
CREATE POLICY "admin read audit log" ON public.audit_log FOR SELECT TO authenticated USING(public.has_role((select auth.uid()),'admin'));
CREATE POLICY "append own audit log" ON public.audit_log FOR INSERT TO authenticated WITH CHECK(actor_id=(select auth.uid()));
CREATE TABLE IF NOT EXISTS public.general_ledger(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),account_code text NOT NULL,debit numeric NOT NULL DEFAULT 0 CHECK(debit>=0),credit numeric NOT NULL DEFAULT 0 CHECK(credit>=0),
 currency_code text NOT NULL DEFAULT 'YER' REFERENCES public.currencies(code),exchange_rate numeric NOT NULL DEFAULT 1 CHECK(exchange_rate>=0.00000001),
 source_table text NOT NULL,source_key uuid NOT NULL,description text NOT NULL,source_date timestamptz NOT NULL DEFAULT now(),created_by uuid,created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS general_ledger_account_idx ON public.general_ledger(account_code);
CREATE INDEX IF NOT EXISTS general_ledger_source_idx ON public.general_ledger(source_table,source_key);
CREATE INDEX IF NOT EXISTS general_ledger_date_idx ON public.general_ledger(source_date DESC);
GRANT SELECT ON public.general_ledger TO authenticated;
GRANT ALL ON public.general_ledger TO service_role;
ALTER TABLE public.general_ledger ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read general ledger" ON public.general_ledger FOR SELECT TO authenticated USING(true);
CREATE TABLE IF NOT EXISTS public.bank_reconciliations(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),account_id uuid NOT NULL REFERENCES public.accounts(id),statement_date date NOT NULL,
 statement_balance numeric(18,4) NOT NULL,book_balance numeric(18,4) NOT NULL,
 difference numeric(18,4) GENERATED ALWAYS AS(statement_balance-book_balance) STORED,
 status text NOT NULL DEFAULT 'open' CHECK(status IN('open','completed')),created_at timestamptz NOT NULL DEFAULT now(),UNIQUE(account_id,statement_date));
GRANT SELECT,INSERT,UPDATE ON public.bank_reconciliations TO authenticated;
GRANT ALL ON public.bank_reconciliations TO service_role;
ALTER TABLE public.bank_reconciliations ENABLE ROW LEVEL SECURITY;
CREATE POLICY "read bank reconciliations" ON public.bank_reconciliations FOR SELECT TO authenticated USING(true);
CREATE POLICY "admin manage bank reconciliations" ON public.bank_reconciliations FOR ALL TO authenticated USING(public.has_role((select auth.uid()),'admin')) WITH CHECK(public.has_role((select auth.uid()),'admin'));
CREATE OR REPLACE VIEW public.v_trial_balance AS
SELECT a.id AS account_id,a.code,a.name_ar,a.account_type,coalesce(sum(jl.debit_base),0) AS total_debit,
 coalesce(sum(jl.credit_base),0) AS total_credit,coalesce(sum(jl.debit_base),0)-coalesce(sum(jl.credit_base),0) AS net_balance
FROM public.accounts a LEFT JOIN public.journal_lines jl ON jl.account_id=a.id
LEFT JOIN public.journal_entries je ON je.id=jl.journal_entry_id AND je.status='posted'
GROUP BY a.id,a.code,a.name_ar,a.account_type;
CREATE OR REPLACE VIEW public.trial_balances AS
SELECT a.id,a.code,a.name_ar,a.account_type,current_date AS date,
 CASE WHEN a.account_type IN('asset','expense') THEN coalesce(sum(jl.debit_base),0)-coalesce(sum(jl.credit_base),0)
 ELSE coalesce(sum(jl.credit_base),0)-coalesce(sum(jl.debit_base),0) END AS balance
FROM public.accounts a LEFT JOIN public.journal_lines jl ON jl.account_id=a.id
LEFT JOIN public.journal_entries je ON je.id=jl.journal_entry_id AND je.status='posted'
WHERE a.is_group=false GROUP BY a.id,a.code,a.name_ar,a.account_type;
GRANT SELECT ON public.v_trial_balance,public.trial_balances TO authenticated;
GRANT ALL ON public.v_trial_balance,public.trial_balances TO service_role;
CREATE OR REPLACE FUNCTION public.get_balances_at_date(p_date date)
RETURNS TABLE(id uuid,code text,name_ar text,account_type text,balance numeric) LANGUAGE sql STABLE AS $$
 SELECT a.id,a.code,a.name_ar,a.account_type,
 CASE WHEN a.account_type IN('asset','expense') THEN coalesce(sum(jl.debit_base) FILTER(WHERE je.id IS NOT NULL),0)-coalesce(sum(jl.credit_base) FILTER(WHERE je.id IS NOT NULL),0)
 ELSE coalesce(sum(jl.credit_base) FILTER(WHERE je.id IS NOT NULL),0)-coalesce(sum(jl.debit_base) FILTER(WHERE je.id IS NOT NULL),0) END AS balance
 FROM public.accounts a LEFT JOIN public.journal_lines jl ON jl.account_id=a.id
 LEFT JOIN public.journal_entries je ON je.id=jl.journal_entry_id AND je.status='posted' AND je.entry_date<=p_date
 WHERE a.is_group=false GROUP BY a.id,a.code,a.name_ar,a.account_type
 $$;
GRANT EXECUTE ON FUNCTION public.get_balances_at_date(date) TO authenticated;

ALTER TABLE public.vouchers ADD COLUMN IF NOT EXISTS operation_id uuid UNIQUE;
CREATE INDEX IF NOT EXISTS vouchers_operation_id_idx ON public.vouchers(operation_id);
CREATE OR REPLACE FUNCTION public.save_voucher_draft_offline(
 _operation_id uuid,_id uuid,_kind text,_customer_id uuid,_payee text,_category text,_amount numeric,
 _currency_code text,_rate_to_yer numeric,_payment_method text,_affects_drawer boolean,_notes text
) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE result uuid;
BEGIN
  SELECT id INTO result FROM public.vouchers WHERE operation_id=_operation_id;
  IF result IS NOT NULL THEN RETURN result; END IF;
  PERFORM pg_advisory_xact_lock(hashtext('save_voucher:'||_operation_id::text));
  SELECT id INTO result FROM public.vouchers WHERE operation_id=_operation_id;
  IF result IS NOT NULL THEN RETURN result; END IF;
  result:=public.save_voucher_draft(_id,_kind,_customer_id,_payee,_category,_amount,_currency_code,_rate_to_yer,_payment_method,_affects_drawer,_notes);
  UPDATE public.vouchers SET operation_id=_operation_id WHERE id=result;
  INSERT INTO public.offline_operation_receipts(operation_id,operation_kind,user_id) VALUES(_operation_id,'save_voucher_draft_offline',auth.uid()) ON CONFLICT(operation_id) DO NOTHING;
  RETURN result;
END $$;
CREATE OR REPLACE FUNCTION public.post_voucher_offline(_id uuid,_operation_id uuid DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
DECLARE op uuid:=coalesce(_operation_id,gen_random_uuid()); v_status text;
BEGIN
  IF EXISTS(SELECT 1 FROM public.offline_operation_receipts WHERE operation_id=op) THEN RETURN; END IF;
  SELECT status INTO v_status FROM public.vouchers WHERE id=_id FOR UPDATE;
  IF v_status IS NULL THEN RAISE EXCEPTION 'السند غير موجود'; END IF;
  IF v_status='posted' THEN RETURN; END IF;
  PERFORM public.post_voucher(_id);
  INSERT INTO public.offline_operation_receipts(operation_id,operation_kind,user_id) VALUES(op,'post_voucher_offline',auth.uid()) ON CONFLICT(operation_id) DO NOTHING;
END $$;
CREATE OR REPLACE FUNCTION public.close_daily_cash_offline(_operation_id uuid,_business_date date,_counts jsonb,_notes text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path=public AS $$
BEGIN
  IF EXISTS(SELECT 1 FROM public.offline_operation_receipts WHERE operation_id=_operation_id) THEN RETURN; END IF;
  PERFORM public.close_daily_cash(_business_date,_counts,_notes);
  INSERT INTO public.offline_operation_receipts(operation_id,operation_kind,user_id) VALUES(_operation_id,'close_daily_cash_offline',auth.uid()) ON CONFLICT(operation_id) DO NOTHING;
END $$;
REVOKE ALL ON FUNCTION public.save_voucher_draft_offline(uuid,uuid,text,uuid,text,text,numeric,text,numeric,text,boolean,text) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.post_voucher_offline(uuid,uuid) FROM PUBLIC,anon;
REVOKE ALL ON FUNCTION public.close_daily_cash_offline(uuid,date,jsonb,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.save_voucher_draft_offline(uuid,uuid,text,uuid,text,text,numeric,text,numeric,text,boolean,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_voucher_offline(uuid,uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.close_daily_cash_offline(uuid,date,jsonb,text) TO authenticated;