-- ============================================================================
-- Migration: Add missing indexes and RLS policies
-- Date: 2026-12-08
-- ============================================================================

-- -----------------------------------------------------
-- 1. MISSING INDEXES: Create indexes on specified columns
-- -----------------------------------------------------

-- sales_settings indexes
CREATE INDEX IF NOT EXISTS idx_sales_settings_default_customer_id ON sales_settings(default_customer_id);
CREATE INDEX IF NOT EXISTS idx_sales_settings_default_warehouse_id ON sales_settings(default_warehouse_id);
CREATE INDEX IF NOT EXISTS idx_sales_settings_default_currency_code ON sales_settings(default_currency_code);

-- fiscal_years index
CREATE INDEX IF NOT EXISTS idx_fiscal_years_closing_entry_id ON fiscal_years(closing_entry_id);

-- general_expenses index
CREATE INDEX IF NOT EXISTS idx_general_expenses_account_id ON general_expenses(account_id);

-- bank_reconciliations index
CREATE INDEX IF NOT EXISTS idx_bank_reconciliations_account_id ON bank_reconciliations(account_id);

-- fixed_assets index
CREATE INDEX IF NOT EXISTS idx_fixed_assets_account_id ON fixed_assets(account_id);

-- recurring_journals indexes
CREATE INDEX IF NOT EXISTS idx_recurring_journals_fiscal_year_id ON recurring_journals(fiscal_year_id);
CREATE INDEX IF NOT EXISTS idx_recurring_journals_fiscal_period_id ON recurring_journals(fiscal_period_id);

-- recurring_journal_lines indexes
CREATE INDEX IF NOT EXISTS idx_recurring_journal_lines_account_id ON recurring_journal_lines(account_id);
CREATE INDEX IF NOT EXISTS idx_recurring_journal_lines_cost_center_id ON recurring_journal_lines(cost_center_id);

-- tax_codes index
CREATE INDEX IF NOT EXISTS idx_tax_codes_account_id ON tax_codes(account_id);

-- vat_returns indexes
CREATE INDEX IF NOT EXISTS idx_vat_returns_fiscal_year_id ON vat_returns(fiscal_year_id);
CREATE INDEX IF NOT EXISTS idx_vat_returns_fiscal_period_id ON vat_returns(fiscal_period_id);

-- general_ledger index
CREATE INDEX IF NOT EXISTS idx_general_ledger_created_by ON general_ledger(created_by);

-- account_mappings indexes
CREATE INDEX IF NOT EXISTS idx_account_mappings_last_used_by ON account_mappings(last_used_by);
CREATE INDEX IF NOT EXISTS idx_account_mappings_account_id ON account_mappings(account_id);

-- -----------------------------------------------------
-- 2. RLS POLICIES: Add policies for backup_allowed_tables and offline_rpc_allowlist
-- -----------------------------------------------------

-- backup_allowed_tables: Allow SELECT for authenticated users
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE tablename = 'backup_allowed_tables' AND policyname = 'backup_allowed_tables_select') THEN
        CREATE POLICY backup_allowed_tables_select ON backup_allowed_tables FOR SELECT TO authenticated USING (true);
    END IF;
END$$;

-- offline_rpc_allowlist: Allow SELECT for authenticated users
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE tablename = 'offline_rpc_allowlist' AND policyname = 'offline_rpc_allowlist_select') THEN
        CREATE POLICY offline_rpc_allowlist_select ON offline_rpc_allowlist FOR SELECT TO authenticated USING (true);
    END IF;
END$$;

-- -----------------------------------------------------
-- 3. VERIFICATION COMMENTS
-- -----------------------------------------------------

COMMENT ON INDEX idx_sales_settings_default_customer_id IS 'Index for quick lookup of default customer';
COMMENT ON INDEX idx_sales_settings_default_warehouse_id IS 'Index for quick lookup of default warehouse';
COMMENT ON INDEX idx_sales_settings_default_currency_code IS 'Index for quick lookup of default currency';
COMMENT ON INDEX idx_fiscal_years_closing_entry_id IS 'Index for quick lookup of closing entry';
COMMENT ON INDEX idx_general_expenses_account_id IS 'Index for quick lookup of account';
COMMENT ON INDEX idx_bank_reconciliations_account_id IS 'Index for quick lookup of account';
COMMENT ON INDEX idx_fixed_assets_account_id IS 'Index for quick lookup of account';
COMMENT ON INDEX idx_recurring_journals_fiscal_year_id IS 'Index for quick lookup of fiscal year';
COMMENT ON INDEX idx_recurring_journals_fiscal_period_id IS 'Index for quick lookup of fiscal period';
COMMENT ON INDEX idx_recurring_journal_lines_account_id IS 'Index for quick lookup of account';
COMMENT ON INDEX idx_recurring_journal_lines_cost_center_id IS 'Index for quick lookup of cost center';
COMMENT ON INDEX idx_tax_codes_account_id IS 'Index for quick lookup of account';
COMMENT ON INDEX idx_vat_returns_fiscal_year_id IS 'Index for quick lookup of fiscal year';
COMMENT ON INDEX idx_vat_returns_fiscal_period_id IS 'Index for quick lookup of fiscal period';
COMMENT ON INDEX idx_general_ledger_created_by IS 'Index for quick lookup of creator';
COMMENT ON INDEX idx_account_mappings_last_used_by IS 'Index for quick lookup of last used by';
COMMENT ON INDEX idx_account_mappings_account_id IS 'Index for quick lookup of account';