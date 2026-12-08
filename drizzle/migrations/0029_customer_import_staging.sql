CREATE TABLE public.customer_import_staging(name text, phone text, balance_yer numeric, customer_type text, notes text);
GRANT ALL ON public.customer_import_staging TO service_role;
ALTER TABLE public.customer_import_staging ENABLE ROW LEVEL SECURITY;