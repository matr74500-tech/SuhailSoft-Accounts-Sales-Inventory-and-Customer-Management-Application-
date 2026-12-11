<!-- coderabbit-ai-generated:v1 -->

# Cash shift smoke test

Run as a regular user on Linux with Node.js and PostgreSQL server tools installed:

```sh
bash tests/sql/run-cash-shift-smoke.sh
```

Set `POSTGRES_BIN_DIR` to the directory containing `initdb`, `pg_ctl` and `psql` if they are not in the directory reported by `pg_config --bindir`. The command starts a disposable local cluster listening only on a private Unix socket and removes it on exit. No Supabase credentials are required.

The test applies the migrations registered in Drizzle's journal. It calls the database operations as an authenticated synthetic admin, opens the shift with 50 YER, sells two 100 YER items, and posts the same sale again to check replay. It returns one item and closes the shift at 150 YER, checking stock from 10 to 8 to 9, cash receipt and refund, and a balanced journal for each document.

This checks the registered SQL and its triggers. A staging environment on Lovable Cloud is still needed to verify deployed migrations, sign-in, browser checkout, employee permissions, and physical devices. Do not use production data for those checks.
