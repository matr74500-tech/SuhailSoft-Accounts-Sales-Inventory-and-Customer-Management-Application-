# Import roadmap

- [x] Inspect the GitHub repository safely and copy the application source.
- [x] Enable Lovable Cloud and add the app's missing packages.
- [x] Apply the 76 source database migrations (grouped into 16 files) and confirm the schema matches the source.
- [x] Verify the build, tests, every screen signed in, and one create/reload flow.
- [x] Owner decided: sign-up keeps email confirmation; admins add staff by username.
- [ ] Owner provides existing records and user exports (waiting on the owner).
- [x] /admin/inventory, sales reports and offline conflict checks read products through the permission-aware lookup.

# Full function check (Dec 8)

- [x] Opened all 71 screens signed in; no failed requests or page errors.
- [x] Exercised every database operation the screens call; fixed the ones that failed at run time (sale draft/post, returns, cash shifts, daily close, opening balances, vouchers, purchase orders, suppliers).
- [x] Rewired quick sale, POS, detailed invoice, order/quotation conversion, sales returns, sales customers, expense delete and price categories onto the permission-checked operations.
- [x] Checked in the browser: product with opening stock, purchase, stocktake, transfer, quick sale, POS sale, detailed invoice, main sales screen, sales return, supplier, customer, voucher, expense, price category, journal entry, cash shift.
- [x] Removed the check's test data and reset numbering and settings.
- [ ] Not checked: barcode camera scanning, Excel/PDF/CSV exports and imports, backup and restore, offline replay, label/catalog printing, cash AI analysis, adding staff users, Android build.
- [ ] Sales reference number, sales rep and due date on the detailed invoice are kept in the notes only (the save operation has no fields for them); needs a decision if they must be stored separately.

# Import into this project (Dec 8, second import)

- [x] Copied app source from the uploaded ZIP; enabled Lovable Cloud.
- [ ] Re-apply the 29 database migrations from the ZIP (/tmp/imp/.../drizzle/migrations) verbatim via the migration tool, in order. Done: 0000–0013 (next: 0014).
- [x] Installed packages from the source package.json.
- [ ] Verify build and screens after all migrations.
