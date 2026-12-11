<!-- LOVABLE:BEGIN -->

> [!IMPORTANT]
> This project is connected to [Lovable](https://lovable.dev). Avoid rewriting
> published git history — force pushing, or rebasing/amending/squashing commits
> that are already pushed — as it rewrites history on Lovable's side and the
> user will likely lose their project history.
>
> Commits you push to the connected branch sync back to Lovable and show up in
> the editor, so keep the branch in a working state.

## What Lovable manages

Rules outside this block are the project's own. Change the pieces below in
Lovable, not by hand. With the [Lovable MCP](https://mcp.lovable.dev)
connected, `send_message` asks Lovable to do it; otherwise ask the user to
use the editor.

- **Database.** Do not add or edit `supabase/migrations/` or `drizzle/`.
  Ask Lovable to change the schema.
- **Generated files.** Do not edit a file whose header says it is automatically
  generated.
- **AI gateway.** Keep model calls on Lovable's gateway, and keep
  `LOVABLE_API_KEY` out of browser code.
- **Connectors.** Lovable provides native connectors. `list_connectors` shows
  which are enabled; `add_connector` only returns the dashboard link. When a
  connector is enabled, calls go through the connector gateway and need
  `LOVABLE_API_KEY`. When Lovable does not provide one, users can bring their
  own key and store it in Secrets.
- **Secrets.** Lovable manages them. Do not put secret values in the repo.

<!-- LOVABLE:END -->

## Imported application contracts

- Keep sales document headers and line items in separate related Cloud tables; this preserves typed nested reads and the imported document fields.
- Use generated Cloud row types, the shared inventory quantity lookup, and trusted auth roles in screens; this prevents schema drift and editable metadata from selecting privileged views.
- Give every content route its own application-specific metadata; this keeps shared links identifiable without changing page content.
- Render an Outlet for nested sales routes while keeping the base sales screen at its own path; this prevents the parent screen from hiding its child pages.
- Scope accounting-only reads to the existing accounting page permission, profile reads to self/admin, and backup-list reads to admin; shared sales lookups need separate access rules to avoid breaking sales.
- Enforce shared lookup reads with the consuming pages' existing employee permissions and offline operation lists with page/action checks; preserve an empty server allowlist instead of widening it locally.
- Keep control variants centralized and use semantic theme and overlay-layer tokens across shared controls; this keeps light/dark styling consistent and menus above their parent windows.
- Share sales document headers and total summaries between quick sales and detailed invoices; this keeps document navigation and monetary presentation consistent without coupling transaction logic.
- Keep dashboard destinations in a typed, permission-filtered shortcut catalog with route tests; this prevents broken saved links and unconnected business controls on the home screen.
- Run cash-history AI analysis in a server function that reads rows with the caller's session and requires admin or cash.close; this keeps prompts and data access server-side and permission-scoped.
- The 76 source database migrations are applied here as 16 grouped files in `drizzle/migrations`; tests that read policy SQL point at the grouped file, since the per-step source files do not exist in this project.
- Write sales invoices only through `src/lib/sales-documents.ts` (save draft, then post), and returns, customers, vouchers, expenses, price categories and reps through their database operations; row-level security denies direct table writes on these tables.
- Read products through the `visible_products` lookup, never `from("products").select`; the table grants no direct read so field permissions hold.
- Never keep two database functions with the same name and different argument lists; give the inner one a distinct name (`*_base`), because same-name overloads are ambiguous to both SQL callers and the API.
- Draft-saving database operations must create the record when the screen sends a new id and edit it only when it exists; screens generate ids up front so offline replays do not duplicate.
- Run the reorder assistant in a server function that reads stock and sales with the caller's session and requires the reorders page; this keeps prompts server-side and field/page permissions in force for what the model sees.
- Accounting entries for posted sales, sales returns, vouchers, purchases and general expenses are written by database triggers through `auto_journal` (idempotent per source); screens never insert these journal rows themselves, so reports stay in step with operations.
- Customer history imported from the old ledger app lives in `customer_legacy_entries` (read-only) and is merged into the customer statement as "legacy" rows; balances already include it.
