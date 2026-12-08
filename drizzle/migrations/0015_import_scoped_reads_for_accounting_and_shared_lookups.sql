ALTER POLICY "read projects" ON public.projects TO authenticated USING ((select public.employee_can((select auth.uid()), 'pages', 'accounting')));
ALTER POLICY "read cost_centers" ON public.cost_centers TO authenticated USING ((select public.employee_can((select auth.uid()), 'pages', 'accounting')));
ALTER POLICY "read recurring_journals" ON public.recurring_journals TO authenticated USING ((select public.employee_can((select auth.uid()), 'pages', 'accounting')));
ALTER POLICY "read recurring_journal_lines" ON public.recurring_journal_lines TO authenticated USING ((select public.employee_can((select auth.uid()), 'pages', 'accounting')));
ALTER POLICY "read tax_codes" ON public.tax_codes TO authenticated USING ((select public.employee_can((select auth.uid()), 'pages', 'accounting')));
ALTER POLICY "read general ledger" ON public.general_ledger TO authenticated USING ((select public.employee_can((select auth.uid()), 'pages', 'accounting')));
ALTER POLICY "read fiscal periods" ON public.fiscal_periods TO authenticated USING ((select public.employee_can((select auth.uid()), 'pages', 'accounting')));
ALTER POLICY "read fiscal years" ON public.fiscal_years TO authenticated USING ((select public.employee_can((select auth.uid()), 'pages', 'accounting')));
ALTER POLICY "read journal entries" ON public.journal_entries TO authenticated USING ((select public.employee_can((select auth.uid()), 'pages', 'accounting')));
ALTER POLICY "read vat_returns" ON public.vat_returns TO authenticated USING ((select public.employee_can((select auth.uid()), 'pages', 'accounting')));
ALTER POLICY "read budgets" ON public.budgets TO authenticated USING ((select public.employee_can((select auth.uid()), 'pages', 'accounting')));
ALTER POLICY "read journal lines" ON public.journal_lines TO authenticated USING ((select public.employee_can((select auth.uid()), 'pages', 'accounting')));
ALTER POLICY "read accounts" ON public.accounts TO authenticated USING ((select public.employee_can((select auth.uid()), 'pages', 'accounting')));
ALTER POLICY "read bank reconciliations" ON public.bank_reconciliations TO authenticated USING ((select public.employee_can((select auth.uid()), 'pages', 'accounting')));
ALTER POLICY "read fixed_assets" ON public.fixed_assets TO authenticated USING ((select public.employee_can((select auth.uid()), 'pages', 'accounting')));
ALTER POLICY "staff read profiles" ON public.profiles TO authenticated USING (id = (select auth.uid()) OR (select public.has_role((select auth.uid()), 'admin')));
ALTER POLICY "read backup allowlist" ON public.backup_allowed_tables TO authenticated USING ((select public.has_role((select auth.uid()), 'admin')));

ALTER POLICY "read tax_codes" ON public.tax_codes TO authenticated USING (true);

ALTER POLICY "read products" ON public.products TO authenticated USING ((select exists (select 1 from unnest(ARRAY['dashboard','inventory','prices','purchases','stocktake','transfers','reorders','catalog','labels','alerts','settings','sales','returns','reports','purchase_orders']) AS p(key) where public.employee_can((select auth.uid()),'pages',p.key))));
ALTER POLICY "read categories" ON public.categories TO authenticated USING ((select exists (select 1 from unnest(ARRAY['dashboard','inventory','prices','purchases','stocktake','transfers','reorders','catalog','labels','alerts','settings','sales','returns','reports','purchase_orders']) AS p(key) where public.employee_can((select auth.uid()),'pages',p.key))));
ALTER POLICY "read fields" ON public.custom_fields TO authenticated USING ((select exists (select 1 from unnest(ARRAY['inventory','prices','purchases','stocktake','transfers','reorders','catalog','labels','alerts','settings','sales','returns']) AS p(key) where public.employee_can((select auth.uid()),'pages',p.key))));
ALTER POLICY "read warehouses" ON public.warehouses TO authenticated USING ((select exists (select 1 from unnest(ARRAY['dashboard','inventory','prices','purchases','stocktake','transfers','reorders','catalog','labels','alerts','settings','sales','returns','reports','purchase_orders']) AS p(key) where public.employee_can((select auth.uid()),'pages',p.key))));
ALTER POLICY "read currencies" ON public.currencies TO authenticated USING ((select exists (select 1 from unnest(ARRAY['dashboard','inventory','prices','purchases','stocktake','transfers','reorders','catalog','labels','alerts','settings','sales','returns','reports','purchase_orders','cash','customers','expenses','accounting']) AS p(key) where public.employee_can((select auth.uid()),'pages',p.key))));
ALTER POLICY "read exchange rates" ON public.exchange_rates TO authenticated USING ((select exists (select 1 from unnest(ARRAY['dashboard','inventory','prices','purchases','stocktake','transfers','reorders','catalog','labels','alerts','settings','sales','returns','reports','purchase_orders','cash','customers','expenses','accounting']) AS p(key) where public.employee_can((select auth.uid()),'pages',p.key))));
ALTER POLICY "read settings" ON public.app_settings TO authenticated USING ((select exists (select 1 from unnest(ARRAY['dashboard','inventory','prices','purchases','stocktake','transfers','reorders','catalog','labels','alerts','settings','sales','returns','reports','purchase_orders','cash','customers','expenses','print_settings','share_settings']) AS p(key) where public.employee_can((select auth.uid()),'pages',p.key))));
ALTER POLICY "read customer payment plans" ON public.customer_payment_plans TO authenticated USING ((select public.employee_can((select auth.uid()),'pages','customers')));
ALTER POLICY "read tax_codes" ON public.tax_codes TO authenticated USING ((select public.employee_can((select auth.uid()),'pages','sales')) OR (select public.employee_can((select auth.uid()),'pages','accounting')));
ALTER POLICY "read offline rpc allowlist" ON public.offline_rpc_allowlist TO authenticated USING (
 CASE rpc_name
 WHEN 'save_payment_plan' THEN public.employee_can((select auth.uid()),'pages','customers') AND public.employee_can((select auth.uid()),'actions','customers.manage')
 WHEN 'save_customer_offline' THEN public.employee_can((select auth.uid()),'pages','customers') AND public.employee_can((select auth.uid()),'actions','customers.manage')
 WHEN 'save_supplier_offline' THEN public.employee_can((select auth.uid()),'pages','suppliers') AND public.employee_can((select auth.uid()),'actions','suppliers.manage')
 WHEN 'save_sale_draft_offline' THEN public.employee_can((select auth.uid()),'pages','sales') AND public.employee_can((select auth.uid()),'actions','sales.draft')
 WHEN 'post_sale_offline' THEN public.employee_can((select auth.uid()),'pages','sales') AND public.employee_can((select auth.uid()),'actions','sales.post')
 WHEN 'post_return_offline' THEN public.employee_can((select auth.uid()),'pages','returns') AND public.employee_can((select auth.uid()),'actions','returns.manage')
 WHEN 'post_purchase_offline' THEN public.employee_can((select auth.uid()),'pages','purchases') AND public.employee_can((select auth.uid()),'actions','purchases.post')
 WHEN 'save_purchase_order_draft_offline' THEN public.employee_can((select auth.uid()),'pages','purchase_orders') AND public.employee_can((select auth.uid()),'actions','purchase_orders.manage')
 WHEN 'set_stock_offline' THEN public.employee_can((select auth.uid()),'pages','stocktake') AND public.employee_can((select auth.uid()),'actions','stocktake.adjust')
 WHEN 'set_stock_batch_offline' THEN public.employee_can((select auth.uid()),'pages','stocktake') AND public.employee_can((select auth.uid()),'actions','stocktake.adjust')
 WHEN 'transfer_shelf_stock_offline' THEN public.employee_can((select auth.uid()),'pages','transfers') AND public.employee_can((select auth.uid()),'actions','transfers.post')
 WHEN 'close_daily_cash_offline' THEN public.employee_can((select auth.uid()),'pages','cash') AND public.employee_can((select auth.uid()),'actions','cash.close')
 WHEN 'save_voucher_draft_offline' THEN public.employee_can((select auth.uid()),'pages','cash') AND public.employee_can((select auth.uid()),'actions','cash.manage')
 WHEN 'post_voucher_offline' THEN public.employee_can((select auth.uid()),'pages','cash') AND public.employee_can((select auth.uid()),'actions','cash.manage')
 WHEN 'record_general_expense_offline' THEN public.employee_can((select auth.uid()),'pages','expenses') AND public.employee_can((select auth.uid()),'actions','expenses.manage')
 WHEN 'save_product_supplier_offline' THEN public.employee_can((select auth.uid()),'pages','inventory') AND public.employee_can((select auth.uid()),'actions','inventory.edit')
 WHEN 'save_product_suppliers_offline' THEN public.employee_can((select auth.uid()),'pages','inventory') AND public.employee_can((select auth.uid()),'actions','inventory.edit')
 WHEN 'save_product_units_offline' THEN public.employee_can((select auth.uid()),'pages','inventory') AND public.employee_can((select auth.uid()),'actions','inventory.edit')
 WHEN 'save_product_opening_balances_offline' THEN public.employee_can((select auth.uid()),'pages','inventory') AND public.employee_can((select auth.uid()),'actions','stocktake.adjust')
 WHEN 'upload_product_image_offline' THEN public.employee_can((select auth.uid()),'pages','inventory') AND public.employee_can((select auth.uid()),'actions','inventory.edit')
 WHEN 'save_catalog_setting_offline' THEN public.employee_can((select auth.uid()),'pages','settings') AND public.employee_can((select auth.uid()),'actions','settings.manage')
 WHEN 'save_product_offline' THEN (public.employee_can((select auth.uid()),'pages','inventory') AND (public.employee_can((select auth.uid()),'actions','inventory.create') OR public.employee_can((select auth.uid()),'actions','inventory.edit'))) OR (public.employee_can((select auth.uid()),'pages','prices') AND public.employee_can((select auth.uid()),'actions','prices.update'))
 ELSE false END
);

ALTER POLICY "read products" ON public.products TO authenticated USING ((select exists (select 1 from unnest(ARRAY['dashboard','inventory','prices','purchases','stocktake','transfers','reorders','catalog','labels','alerts','settings','sales','returns','reports','purchase_orders','suppliers','sales_reps']) AS p(key) where public.employee_can((select auth.uid()),'pages',p.key))));
CREATE OR REPLACE FUNCTION public.visible_products()
 RETURNS SETOF jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'غير مصرح'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM unnest(ARRAY['inventory','sales','reports','dashboard','prices','purchases','purchase_orders','suppliers','stocktake','transfers','reorders','catalog','labels','alerts','settings','returns','sales_reps']) x
    WHERE public.employee_can(auth.uid(),'pages',x)
  ) THEN RETURN; END IF;
  RETURN QUERY
    SELECT (
      SELECT jsonb_object_agg(e.key,
        CASE
          WHEN e.key IN ('id','created_at','updated_at') OR public.employee_can(auth.uid(),'fields',e.key)
          THEN CASE
            WHEN e.key='attributes'
              AND EXISTS(SELECT 1 FROM public.employee_permissions WHERE user_id=auth.uid())
              AND NOT public.has_role(auth.uid(),'admin')
            THEN coalesce(
              (SELECT jsonb_object_agg(a.key,a.value) FROM jsonb_each(e.value) a
                WHERE public.employee_can(auth.uid(),'fields','attribute:'||a.key)),
              '{}'::jsonb
            )
            ELSE e.value
          END
          ELSE 'null'::jsonb
        END
      )
      FROM jsonb_each(to_jsonb(p)) e
    )
    FROM public.products p ORDER BY p.name;
END $function$;
REVOKE ALL ON FUNCTION public.visible_products() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.visible_products() TO authenticated;