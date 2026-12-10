ALTER TABLE public.vouchers ADD COLUMN IF NOT EXISTS supplier_id uuid REFERENCES public.suppliers(id) ON DELETE RESTRICT;
ALTER TABLE public.vouchers ADD COLUMN IF NOT EXISTS wallet_id uuid REFERENCES public.wallets_(id) ON DELETE RESTRICT;
CREATE INDEX IF NOT EXISTS vouchers_supplier_id_idx ON public.vouchers(supplier_id);
CREATE INDEX IF NOT EXISTS vouchers_wallet_id_idx ON public.vouchers(wallet_id);
-- Full save_voucher_draft populates supplier_id + wallet_id; fn_generate_voucher_journal
-- reads vouchers.wallet_id first, falls back to name only for legacy rows;
-- payment lines carry party_type='supplier', party_id=vouchers.supplier_id on the accounts_payable line.
-- Full replacement bodies were applied remotely; do not run only this snippet on a fresh base without base migrations.
