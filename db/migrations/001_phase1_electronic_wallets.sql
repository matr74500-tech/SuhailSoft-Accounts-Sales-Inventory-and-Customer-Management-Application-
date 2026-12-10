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
