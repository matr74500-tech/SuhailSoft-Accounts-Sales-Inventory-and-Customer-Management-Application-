import { createServerFn } from "@tanstack/react-start";
import { z } from "zod";
import { requireSupabaseAuth } from "@/integrations/supabase/auth-middleware";
import { analyzeCashRows } from "./cash-analysis.server";

export const analyzeCashPeriod = createServerFn({ method: "POST" })
  .middleware([requireSupabaseAuth])
  .inputValidator((d: unknown) =>
    z
      .object({
        from: z.string().regex(/^\d{4}-\d{2}-\d{2}$/),
        to: z.string().regex(/^\d{4}-\d{2}-\d{2}$/),
      })
      .parse(d),
  )
  .handler(async ({ data, context }) => {
    const { supabase, userId } = context;
    const [{ data: isAdmin }, { data: canClose }] = await Promise.all([
      supabase.rpc("has_role", { _user_id: userId, _role: "admin" }),
      supabase.rpc("employee_can", { _user_id: userId, _kind: "actions", _key: "cash.close" }),
    ]);
    if (!isAdmin && !canClose)
      return { ok: false as const, error: "التحليل متاح لمدير الصندوق فقط." };
    if (data.from > data.to)
      return { ok: false as const, error: "تاريخ البداية يجب أن يسبق تاريخ النهاية." };
    const end = new Date(`${data.to}T00:00:00`);
    end.setDate(end.getDate() + 1);
    const { data: rows, error } = await supabase
      .from("cash_transactions")
      .select(
        "created_at, amount, currency_code, payment_method, source_type, source_id, created_by, affects_drawer",
      )
      .gte("created_at", `${data.from}T00:00:00`)
      .lt("created_at", end.toISOString())
      .order("created_at")
      .limit(2000);
    if (error) return { ok: false as const, error: "تعذّر قراءة حركات الصندوق." };
    if (!rows.length) return { ok: false as const, error: "لا توجد حركات في هذه الفترة." };
    return analyzeCashRows(rows, data.from, data.to);
  });
