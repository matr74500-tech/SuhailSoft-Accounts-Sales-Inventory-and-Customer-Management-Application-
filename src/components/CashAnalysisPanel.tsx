import { useState } from "react";
import { useServerFn } from "@tanstack/react-start";
import { useMutation } from "@tanstack/react-query";
import { format, subDays } from "date-fns";
import { Sparkles, Loader2 } from "lucide-react";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { analyzeCashPeriod } from "@/lib/cash-analysis.functions";

export function CashAnalysisPanel() {
  const [from, setFrom] = useState(() => format(subDays(new Date(), 6), "yyyy-MM-dd"));
  const [to, setTo] = useState(() => format(new Date(), "yyyy-MM-dd"));
  const analyze = useServerFn(analyzeCashPeriod);
  const mutation = useMutation({ mutationFn: () => analyze({ data: { from, to } }) });
  const result = mutation.data;
  return (
    <section
      className="rounded-xl bg-card p-5 shadow-card space-y-4"
      aria-labelledby="cash-ai-title"
    >
      <div>
        <h2 id="cash-ai-title" className="flex items-center gap-2 text-lg font-bold">
          <Sparkles className="size-5 text-primary" />
          تحليل ذكي لحركات الصندوق
        </h2>
        <p className="text-sm text-muted-foreground">
          اختر فترة ليكشف التحليل الأنماط غير المعتادة ويقترح نقاط تحقق. النتائج إرشادية وتحتاج
          مراجعتك.
        </p>
      </div>
      <div className="grid gap-3 sm:grid-cols-[1fr_1fr_auto] sm:items-end lg:max-w-2xl">
        <div className="space-y-1">
          <Label htmlFor="cash-ai-from">من تاريخ</Label>
          <Input
            id="cash-ai-from"
            type="date"
            value={from}
            onChange={(e) => setFrom(e.target.value)}
          />
        </div>
        <div className="space-y-1">
          <Label htmlFor="cash-ai-to">إلى تاريخ</Label>
          <Input id="cash-ai-to" type="date" value={to} onChange={(e) => setTo(e.target.value)} />
        </div>
        <Button onClick={() => mutation.mutate()} disabled={mutation.isPending || !from || !to}>
          {mutation.isPending ? (
            <>
              <Loader2 className="animate-spin" />
              جارٍ التحليل…
            </>
          ) : (
            <>
              <Sparkles />
              حلّل الفترة
            </>
          )}
        </Button>
      </div>
      {mutation.isError && (
        <p role="alert" className="text-sm font-bold text-destructive">
          تعذّر إكمال التحليل، حاول مرة أخرى.
        </p>
      )}
      {result && !result.ok && (
        <p role="alert" className="text-sm font-bold text-destructive">
          {result.error}
        </p>
      )}
      {result?.ok && (
        <div
          className="rounded-lg border border-primary/20 bg-secondary p-4"
          data-testid="cash-ai-result"
        >
          <div className="mb-2 text-xs font-bold text-muted-foreground">
            تم تحليل {result.count} حركة
          </div>
          <div className="whitespace-pre-wrap text-sm leading-7">
            {result.text.replace(/\*\*/g, "")}
          </div>
        </div>
      )}
    </section>
  );
}
