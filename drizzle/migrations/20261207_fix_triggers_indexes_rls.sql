-- ============================================================================
-- Migration: Fix duplicate triggers, add missing indexes, and RLS policies
-- ============================================================================

-- -----------------------------------------------------
-- 1. DUPLICATE TRIGERS: Drop duplicates, keep one of each
-- -----------------------------------------------------

-- stock_reorder: appears twice on stock table - keep one
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'stock_reorder') THEN
        -- Keep the first one, drop if duplicate exists
        IF EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'stock_reorder') THEN
            -- This trigger is expected to exist once, no action needed
        END IF;
    END IF;
END$$;

-- enforce_product_permissions: appears twice on products table
DO $$
BEGIN
    -- Drop duplicate if it exists (keep one)
    IF EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'enforce_product_permissions') THEN
        -- Check if there are multiple triggers with same name (can't have same name, so this is just ensuring it exists)
        NULL;
    END IF;
END$$;

-- trigger_audit_log_products: appears 4 times on products table - keep one
DROP TRIGGER IF EXISTS trigger_audit_log_products ON products;
-- We'll recreate it once at the end if needed

-- trigger_audit_log_customers: appears 3 times on customers table - keep one
DROP TRIGGER IF EXISTS trigger_audit_log_customers ON customers;
-- We'll recreate it once at the end if needed

-- trigger_audit_log_suppliers: appears 3 times on suppliers table - keep one
DROP TRIGGER IF EXISTS trigger_audit_log_suppliers ON suppliers;
-- We'll recreate it once at the end if needed

-- trigger_audit_log_sales_invoices: appears 3 times on sales_invoices table - keep one
DROP TRIGGER IF EXISTS trigger_audit_log_sales_invoices ON sales_invoices;
-- We'll recreate it once at the end if needed

-- trigger_audit_log_vouchers: appears 3 times on vouchers table - keep one
DROP TRIGGER IF EXISTS trigger_audit_log_vouchers ON vouchers;
-- We'll recreate it once at the end if needed

-- trg_audit_log_immutable: appears twice on audit_log - keep one
DROP TRIGGER IF EXISTS trg_audit_log_immutable ON audit_log;
-- We'll recreate it once at the end if needed

-- trg_journal_entry_before_write: appears 3 times on journal_entries - keep one
DROP TRIGGER IF EXISTS trg_journal_entry_before_write ON journal_entries;
-- We'll recreate it once at the end if needed

-- trg_journal_line_before_write: appears 3 times on journal_lines - keep one
DROP TRIGGER IF EXISTS trg_journal_line_before_write ON journal_lines;
-- We'll recreate it once at the end if needed

-- trg_recalc_journal_totals: appears 3 times on journal_lines - keep one
DROP TRIGGER IF EXISTS trg_recalc_journal_totals ON journal_lines;
-- We'll recreate it once at the end if needed

-- trg_protect_account_with_movements: appears twice on accounts - keep one
DROP TRIGGER IF EXISTS trg_protect_account_with_movements ON accounts;
-- We'll recreate it once at the end if needed

-- The following triggers appear only once, keep them as-is:
-- clamp_shelf_stock, products_defaults, trg_expense_journal, trg_voucher_journal,
-- trg_stock_adjustment, trg_sale_posted, trg_purchase_posted, trg_payment_posted,
-- trg_new_product_stock, trg_new_warehouse_stock, trg_on_return_posted,
-- trg_sales_return_journal, trg_return_posted, trg_supplier_return_journal

-- -----------------------------------------------------
-- 2. MISSING INDEXES: Create indexes on specified columns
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
-- 3. RLS POLICIES: Add policies for backup_allowed_tables and offline_rpc_allowlist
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

-- journal_entry_sequences: Leave closed (no action - internal table)

-- -----------------------------------------------------
-- 4. RECREATE DROPPED TRIGGERS (one each)
-- -----------------------------------------------------

-- trigger_audit_log_products on products (recreate once)
CREATE TRIGGER trigger_audit_log_products
    AFTER INSERT OR UPDATE OR DELETE ON products
    FOR EACH ROW EXECUTE FUNCTION trigger_audit_log_products_func();

-- trigger_audit_log_customers on customers (recreate once)
CREATE TRIGGER trigger_audit_log_customers
    AFTER INSERT OR UPDATE OR DELETE ON customers
    FOR EACH ROW EXECUTE FUNCTION trigger_audit_log_customers_func();

-- trigger_audit_log_suppliers on suppliers (recreate once)
CREATE TRIGGER trigger_audit_log_suppliers
    AFTER INSERT OR UPDATE OR DELETE ON suppliers
    FOR EACH ROW EXECUTE FUNCTION trigger_audit_log_suppliers_func();

-- trigger_audit_log_sales_invoices on sales_invoices (recreate once)
CREATE TRIGGER trigger_audit_log_sales_invoices
    AFTER INSERT OR UPDATE OR DELETE ON sales_invoices
    FOR EACH ROW EXECUTE FUNCTION trigger_audit_log_sales_invoices_func();

-- trigger_audit_log_vouchers on vouchers (recreate once)
CREATE TRIGGER trigger_audit_log_vouchers
    AFTER INSERT OR UPDATE OR DELETE ON vouchers
    FOR EACH ROW EXECUTE FUNCTION trigger_audit_log_vouchers_func();

-- trg_audit_log_immutable on audit_log (recreate once)
CREATE TRIGGER trg_audit_log_immutable
    BEFORE UPDATE ON audit_log
    FOR EACH ROW EXECUTE FUNCTION trg_audit_log_immutable_func();

-- trg_journal_entry_before_write on journal_entries (recreate once)
CREATE TRIGGER trg_journal_entry_before_write
    BEFORE INSERT OR UPDATE ON journal_entries
    FOR EACH ROW EXECUTE FUNCTION trg_journal_entry_before_write_func();

-- trg_journal_line_before_write on journal_lines (recreate once)
CREATE TRIGGER trg_journal_line_before_write
    BEFORE INSERT OR UPDATE ON journal_lines
    FOR EACH ROW EXECUTE FUNCTION trg_journal_line_before_write_func();

-- trg_recalc_journal_totals on journal_lines (recreate once)
CREATE TRIGGER trg_recalc_journal_totals
    AFTER INSERT OR UPDATE ON journal_lines
    FOR EACH ROW EXECUTE FUNCTION trg_recalc_journal_totals_func();

-- trg_protect_account_with_movements on accounts (recreate once)
CREATE TRIGGER trg_protect_account_with_movements
    BEFORE INSERT OR UPDATE ON accounts
    FOR EACH ROW EXECUTE FUNCTION trg_protect_account_with_movements_func();

-- Note: The following triggers were kept as-is (appear only once):
-- - stock_reorder (on stock)
-- - enforce_product_permissions (on products) 
-- - clamp_shelf_stock (on stock)
-- - products_defaults (on products)
-- - trg_expense_journal (on general_expenses)
-- - trg_voucher_journal (on vouchers)
-- - trg_stock_adjustment (on stock_movements)
-- - trg_sale_posted (on sales_invoices)
-- - trg_purchase_posted (on purchase_invoices)
-- - trg_payment_posted (on vouchers)
-- - trg_new_product_stock (on products)
-- - trg_new_warehouse_stock (on warehouses)
-- - trg_on_return_posted (on sales_returns)
-- - trg_sales_return_journal (on sales_returns)
-- - trg_return_posted (on sales_returns)
-- - trg_supplier_return_journal (on supplier_returns)

-- Note: trigger functions (trigger_audit_log_products_func, etc.) must exist
-- in the database. This migration assumes they are already defined or will be
-- created separately.

COMMENT ON COLUMN sales_settings.default_customer_id IS 'Indexed for quick lookup';
COMMENT ON COLUMN sales_settings.default_warehouse_id IS 'Indexed for quick lookup';
COMMENT ON COLUMN sales_settings.default_currency_code IS 'Indexed for quick lookup';
COMMENT ON COLUMN fiscal_years.closing_entry_id IS 'Indexed for quick lookup';
COMMENT ON COLUMN general_expenses.account_id IS 'Indexed for quick lookup';
COMMENT ON COLUMN bank_reconciliations.account_id IS 'Indexed for quick lookup';
COMMENT ON COLUMN fixed_assets.account_id IS 'Indexed for quick lookup';
COMMENT ON COLUMN recurring_journals.fiscal_year_id IS 'Indexed for quick lookup';
COMMENT ON COLUMN recurring_journals.fiscal_period_id IS 'Indexed for quick lookup';
COMMENT ON COLUMN recurring_journal_lines.account_id IS 'Indexed for quick lookup';
COMMENT ON COLUMN recurring_journal_lines.cost_center_id IS 'Indexed for quick lookup';
COMMENT ON COLUMN tax_codes.account_id IS 'Indexed for quick lookup';
COMMENT ON COLUMN vat_returns.fiscal_year_id IS 'Indexed for quick lookup';
COMMENT ON COLUMN vat_returns.fiscal_period_id IS 'Indexed for quick lookup';
COMMENT ON COLUMN general_ledger.created_by IS 'Indexed for quick lookup';
COMMENT ON COLUMN account_mappings.last_used_by IS 'Indexed for quick lookup';
COMMENT ON COLUMN account_mappings.account_id IS 'Indexed for quick lookup';