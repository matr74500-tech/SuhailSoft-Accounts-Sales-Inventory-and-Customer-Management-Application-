import { readFileSync } from "node:fs";
import { describe, expect, it } from "vitest";
import { isPermitted } from "../lib/permissions";

const migration = [
  "drizzle/migrations/0015_import_scoped_reads_for_accounting_and_shared_lookups.sql",
]
  .map((path) => readFileSync(path, "utf8"))
  .join("\n");
const policies = new Map(
  [
    ...migration.matchAll(
      /ALTER POLICY "[^"]+" ON public\.(\w+) TO authenticated USING \(([^;]+)\);/g,
    ),
  ].map((match) => [match[1], match[2]]),
);

describe("selected Cloud read permission guards", () => {
  const accountingTables = [
    "projects",
    "cost_centers",
    "recurring_journals",
    "recurring_journal_lines",
    "general_ledger",
    "fiscal_periods",
    "fiscal_years",
    "journal_entries",
    "vat_returns",
    "budgets",
    "journal_lines",
    "accounts",
    "bank_reconciliations",
    "fixed_assets",
  ];
  it.each(accountingTables)("%s requires the accounting page permission", (table) => {
    const guard = policies.get(table);
    expect(guard).toBeDefined();
    expect(guard).toMatch(/employee_can\(\(select auth.uid\(\)\), 'pages', 'accounting'\)/);
    expect(guard).not.toMatch(/\btrue\b|\bor\b/i);
  });
  it("profiles allow only self or administrator", () => {
    expect(policies.get("profiles")).toMatch(
      /id = \(select auth.uid\(\)\) OR \(select public.has_role\(\(select auth.uid\(\)\), 'admin'\)\)/,
    );
  });
  it("backup inclusion lists require an administrator", () => {
    const guard = policies.get("backup_allowed_tables");
    expect(guard).toMatch(/has_role\(\(select auth.uid\(\)\), 'admin'\)/);
    expect(guard).not.toMatch(/\btrue\b|\bor\b/i);
  });
  it("default cashiers and storekeepers cannot read accounting", () => {
    expect(isPermitted(["cashier"], null, "pages", "accounting")).toBe(false);
    expect(isPermitted(["storekeeper"], null, "pages", "accounting")).toBe(false);
  });
  it("explicit accounting permission permits accounting", () => {
    expect(
      isPermitted(
        ["cashier"],
        { pages: ["accounting"], actions: [], fields: [] },
        "pages",
        "accounting",
      ),
    ).toBe(true);
  });
  it("administrators retain accounting access", () => {
    expect(
      isPermitted(["admin"], { pages: [], actions: [], fields: [] }, "pages", "accounting"),
    ).toBe(true);
  });
  it.each([
    "products",
    "categories",
    "custom_fields",
    "warehouses",
    "currencies",
    "exchange_rates",
    "app_settings",
    "tax_codes",
    "customer_payment_plans",
  ])("%s uses account page permissions, not unrestricted reads", (table) => {
    expect(policies.get(table)).toContain("employee_can");
    expect(policies.get(table)).not.toMatch(/^true$|IS NOT NULL/i);
  });
  it("tax lookups remain accessible to sales and accounting only", () => {
    expect(policies.get("tax_codes")).toContain("'pages','sales'");
    expect(policies.get("tax_codes")).toContain("'pages','accounting'");
    expect(policies.get("tax_codes")).not.toContain("'pages','dashboard'");
  });
  it("payment plans require customer-page permission", () => {
    expect(policies.get("customer_payment_plans")).toBe(
      "(select public.employee_can((select auth.uid()),'pages','customers'))",
    );
  });
  it("sales operations require both sales page and action permissions", () => {
    expect(policies.get("offline_rpc_allowlist")).toContain(
      "WHEN 'post_sale_offline' THEN public.employee_can((select auth.uid()),'pages','sales') AND public.employee_can((select auth.uid()),'actions','sales.post')",
    );
    expect(policies.get("offline_rpc_allowlist")).toContain("ELSE false END");
  });
  it("product lookups preserve supplier, return and representative page access", () => {
    expect(policies.get("products")).toContain("'suppliers'");
    expect(policies.get("products")).toContain("'returns'");
    expect(policies.get("products")).toContain("'sales_reps'");
    expect(migration).toContain("public.employee_can(auth.uid(),'fields',e.key)");
  });
});
