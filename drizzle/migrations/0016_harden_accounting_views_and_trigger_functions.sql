ALTER VIEW public.v_trial_balance SET (security_invoker = true);
ALTER VIEW public.trial_balances SET (security_invoker = true);
ALTER VIEW public.v_budget_vs_actual SET (security_invoker = true);

REVOKE ALL ON FUNCTION public.check_reorder() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.clamp_shelf_stock() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_product_permissions() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.handle_new_user() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.product_defaults() FROM PUBLIC, anon, authenticated;