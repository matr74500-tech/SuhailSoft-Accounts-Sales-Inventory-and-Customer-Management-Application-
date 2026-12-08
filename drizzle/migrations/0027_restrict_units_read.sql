DROP POLICY IF EXISTS "read units" ON public.units;
CREATE POLICY "read units" ON public.units FOR SELECT TO authenticated
USING ((SELECT EXISTS (
  SELECT 1 FROM unnest(ARRAY['dashboard','inventory','prices','purchases','stocktake','transfers','reorders','catalog','labels','alerts','settings','sales','returns','reports','purchase_orders']) AS p(key)
  WHERE public.employee_can((SELECT auth.uid()), 'pages', p.key)
)));