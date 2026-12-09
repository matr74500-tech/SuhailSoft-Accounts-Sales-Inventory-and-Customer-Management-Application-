import { useEffect, useState } from "react";
import { createFileRoute, useNavigate } from "@tanstack/react-router";
import { Eye } from "lucide-react";
import { AppShell } from "@/components/AppShell";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import { supabase } from "@/integrations/supabase/client";
import type { Tables } from "@/integrations/supabase/types";

type GeneralLedgerSearch = {
  page: number;
  from: string;
  to: string;
  account: string;
};

export const Route = createFileRoute("/accounting/general-ledger")({
  head: () => ({
    meta: [
      { title: "دفتر الأستاذ العام | نظام المخزون الذكي" },
      { name: "description", content: "دفتر الأستاذ العام وإدارة بياناتها في نظام المخزون الذكي." },
      { property: "og:title", content: "دفتر الأستاذ العام | نظام المخزون الذكي" },
      {
        property: "og:description",
        content: "دفتر الأستاذ العام وإدارة بياناتها في نظام المخزون الذكي.",
      },
      { property: "og:type", content: "website" },
      { name: "twitter:card", content: "summary" },
    ],
  }),
  validateSearch: (search: Record<string, unknown>): GeneralLedgerSearch => ({
    page: Math.max(1, Number(search["page"]) || 1),
    from: typeof search["from"] === "string" ? search["from"] : "",
    to: typeof search["to"] === "string" ? search["to"] : "",
    account: typeof search["account"] === "string" ? search["account"] : "",
  }),
  component: GeneralLedgerPage,
});

export function GeneralLedgerPage() {
  const search = Route.useSearch();
  const navigate = useNavigate();
  const [entries, setEntries] = useState<Tables<"general_ledger">[]>([]);
  const [total, setTotal] = useState(0);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState("");
  const limit = 20;

  useEffect(() => {
    let active = true;
    setLoading(true);
    setError("");
    const offset = (search.page - 1) * limit;
    let query = supabase
      .from("general_ledger")
      .select("*", { count: "exact" })
      .order("source_date", { ascending: false })
      .range(offset, offset + limit - 1);
    if (search.from) query = query.gte("source_date", search.from);
    if (search.to) query = query.lte("source_date", `${search.to}T23:59:59.999Z`);
    if (search.account) query = query.eq("account_code", search.account);
    query.then(({ data, count, error: queryError }) => {
      if (!active) return;
      if (queryError) setError(queryError.message);
      setEntries(data ?? []);
      setTotal(count ?? 0);
      setLoading(false);
    });
    return () => {
      active = false;
    };
  }, [search.page, search.from, search.to, search.account]);

  function updateFilters(patch: Partial<GeneralLedgerSearch>) {
    void navigate({
      to: "/accounting/general-ledger",
      search: { ...search, ...patch, page: patch.page ?? 1 },
    });
  }

  const formatDate = (value: string) => {
    const date = new Date(value);
    return Number.isNaN(date.getTime())
      ? ""
      : `${date.getDate()}/${date.getMonth() + 1}/${date.getFullYear()}`;
  };

  return (
    <AppShell title="السجل المحاسبي العام">
      <div className="p-4 space-y-4">
        <h2 className="text-xl font-bold">السجل المحاسبي العام</h2>
        <div className="flex flex-wrap gap-4">
          <div>
            <Label>من التاريخ</Label>
            <Input
              type="date"
              value={search.from}
              onChange={(event) => updateFilters({ from: event.target.value })}
            />
          </div>
          <div>
            <Label>إلى التاريخ</Label>
            <Input
              type="date"
              value={search.to}
              onChange={(event) => updateFilters({ to: event.target.value })}
            />
          </div>
          <div>
            <Label>كود الحساب</Label>
            <Input
              value={search.account}
              placeholder="1000"
              onChange={(event) => updateFilters({ account: event.target.value })}
            />
          </div>
        </div>
        {loading && <p>جاري تحميل البيانات...</p>}
        {error && <p className="text-destructive">حدث خطأ: {error}</p>}
        {!loading && entries.length === 0 && <p>لا توجد قيود تطابق معايير الفلترة</p>}
        {entries.length > 0 && (
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead>التاريخ</TableHead>
                <TableHead>الوصف</TableHead>
                <TableHead>كود الحساب</TableHead>
                <TableHead className="text-right">مدين</TableHead>
                <TableHead className="text-right">دائن</TableHead>
                <TableHead>العملة</TableHead>
                <TableHead>المصدر</TableHead>
                <TableHead>التفاصيل</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {entries.map((entry) => (
                <TableRow key={entry.id}>
                  <TableCell>{formatDate(entry.source_date)}</TableCell>
                  <TableCell>{entry.description}</TableCell>
                  <TableCell>{entry.account_code}</TableCell>
                  <TableCell className="text-right">
                    {Number(entry.debit).toLocaleString()}
                  </TableCell>
                  <TableCell className="text-right">
                    {Number(entry.credit).toLocaleString()}
                  </TableCell>
                  <TableCell>{entry.currency_code}</TableCell>
                  <TableCell>{entry.source_table}</TableCell>
                  <TableCell>
                    <Button size="icon" variant="ghost" aria-label="عرض التفاصيل">
                      <Eye className="size-4" />
                    </Button>
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        )}
        <div className="flex items-center justify-between">
          <span>
            {entries.length} من {total} قيد
          </span>
          <div className="flex gap-2">
            <Button
              variant="outline"
              disabled={search.page <= 1}
              onClick={() => updateFilters({ page: Math.max(1, search.page - 1) })}
            >
              السابق
            </Button>
            <Button
              variant="outline"
              disabled={search.page * limit >= total}
              onClick={() => updateFilters({ page: search.page + 1 })}
            >
              التالي
            </Button>
          </div>
        </div>
      </div>
    </AppShell>
  );
}
