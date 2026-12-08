DROP TRIGGER IF EXISTS product_units_keep_defaults ON public.product_units;
CREATE OR REPLACE FUNCTION public.trg_keep_default_product_units()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN
  IF EXISTS(SELECT 1 FROM public.products WHERE id=OLD.product_id) THEN
    PERFORM public.sync_default_product_units(OLD.product_id);
  END IF;
  RETURN NULL;
END $$;
CREATE CONSTRAINT TRIGGER product_units_keep_defaults AFTER DELETE ON public.product_units
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION public.trg_keep_default_product_units();