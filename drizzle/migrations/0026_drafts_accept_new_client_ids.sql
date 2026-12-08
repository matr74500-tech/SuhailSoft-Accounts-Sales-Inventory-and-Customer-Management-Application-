DO $$
DECLARE
  def text;
  patches text[][] := ARRAY[
    ARRAY['public.save_purchase_order_draft(uuid,uuid,uuid,text,jsonb)',
          'IF _id IS NULL THEN',
          'IF _id IS NULL OR NOT EXISTS (SELECT 1 FROM public.purchase_orders po WHERE po.id=_id) THEN'],
    ARRAY['public.save_purchase_order_draft(uuid,uuid,uuid,text,jsonb)',
          'INSERT INTO public.purchase_orders (supplier_id,warehouse_id,notes,created_by)',
          'INSERT INTO public.purchase_orders (id,supplier_id,warehouse_id,notes,created_by)'],
    ARRAY['public.save_purchase_order_draft(uuid,uuid,uuid,text,jsonb)',
          'VALUES (_supplier_id,_warehouse,_notes,auth.uid()) RETURNING id INTO order_id;',
          'VALUES (coalesce(_id,gen_random_uuid()),_supplier_id,_warehouse,_notes,auth.uid()) RETURNING id INTO order_id;'],
    ARRAY['public.save_purchase_order_draft(uuid,uuid,uuid,text,jsonb)',
          'WHERE purchase_order_items.order_id=order_id;',
          'WHERE purchase_order_items.order_id=_id;'],
    ARRAY['public.save_voucher_draft(uuid,text,uuid,text,text,numeric,text,numeric,text,boolean,text)',
          'IF _id IS NULL THEN',
          'IF _id IS NULL OR NOT EXISTS (SELECT 1 FROM public.vouchers v WHERE v.id=_id) THEN'],
    ARRAY['public.save_voucher_draft(uuid,text,uuid,text,text,numeric,text,numeric,text,boolean,text)',
          'INSERT INTO public.vouchers (kind, customer_id,',
          'INSERT INTO public.vouchers (id, kind, customer_id,'],
    ARRAY['public.save_voucher_draft(uuid,text,uuid,text,text,numeric,text,numeric,text,boolean,text)',
          'VALUES (_kind, _customer_id, nullif(btrim(_payee),',
          'VALUES (coalesce(_id, gen_random_uuid()), _kind, _customer_id, nullif(btrim(_payee),'],
    ARRAY['public.save_supplier(uuid,text,text,text,text,text)',
          'IF _id IS NULL THEN',
          'IF _id IS NULL OR NOT EXISTS (SELECT 1 FROM public.suppliers s WHERE s.id=_id) THEN'],
    ARRAY['public.save_supplier(uuid,text,text,text,text,text)',
          'INSERT INTO public.suppliers(name,phone,address,notes,code) VALUES(btrim(_name),',
          'INSERT INTO public.suppliers(id,name,phone,address,notes,code) VALUES(coalesce(_id,gen_random_uuid()),btrim(_name),']
  ];
  i int;
BEGIN
  FOR i IN 1 .. array_length(patches, 1) LOOP
    def := pg_get_functiondef(patches[i][1]::regprocedure);
    IF position(patches[i][2] in def) = 0 THEN
      RAISE EXCEPTION 'expected text not found in %: %', patches[i][1], patches[i][2];
    END IF;
    def := replace(def, patches[i][2], patches[i][3]);
    EXECUTE def;
  END LOOP;
END $$;