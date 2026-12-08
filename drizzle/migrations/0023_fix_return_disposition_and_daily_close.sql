DO $$
DECLARE def text;
BEGIN
  def := pg_get_functiondef('public.post_return(uuid,uuid,uuid,text,uuid,text,numeric,text,text,text,jsonb)'::regprocedure);
  IF position('coalesce(line->''disposition'',''restock'')' in def) = 0 THEN
    RAISE EXCEPTION 'post_return: expected text not found';
  END IF;
  def := replace(def, 'coalesce(line->''disposition'',''restock'')', 'coalesce(line->>''disposition'',''restock'')');
  EXECUTE def;

  def := pg_get_functiondef('public.close_daily_cash(date,jsonb,text)'::regprocedure);
  IF position('WHERE currencies.code=code AND active' in def) = 0 THEN
    RAISE EXCEPTION 'close_daily_cash: expected text not found';
  END IF;
  def := replace(def, 'WHERE currencies.code=code AND active', 'WHERE currencies.code=(item->>''currency_code'') AND currencies.active');
  EXECUTE def;
END $$;