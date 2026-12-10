INSERT INTO public.offline_rpc_allowlist(rpc_name,allowed)VALUES('post_sale_with_payments',true)ON CONFLICT(rpc_name)DO UPDATE SET allowed=true;
