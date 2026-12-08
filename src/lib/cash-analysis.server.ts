import { streamResponse, GatewayError } from "@lovable.dev/ai-gateway";

export async function analyzeCashRows(rows: object[], from: string, to: string) {
  try {
    const stream = await streamResponse({
      model: "openai/gpt-6-astra",
      instructions:
        "أنت مدقق مالي لنظام صندوق تجاري. حلّل حركات الصندوق المرسلة واكتب بالعربية بصيغة Markdown بسيطة: ١) ملخص قصير للفترة، ٢) الأنماط غير المعتادة مع ذكر التاريخ والمبلغ والمرجع لكل نمط (مثل مبالغ كبيرة شاذة، مرتجعات متكررة، حركات خارج أوقات العمل، أرقام مستديرة متكررة، تكرار نفس المرجع، تركّز حركات لدى مستخدم واحد)، ٣) قائمة نقاط تحقق عملية مرقّمة لمدير الصندوق. لا تختلق بيانات، وإن لم تجد شيئًا غير معتاد فاذكر ذلك صراحة. المبالغ السالبة مدفوعات والموجبة مقبوضات.",
      input: `الفترة من ${from} إلى ${to}. عدد الحركات ${rows.length}.\n${JSON.stringify(rows)}`,
    });
    let text = "";
    for await (const event of stream) {
      if (event.type === "response.output_text.delta") text += event.delta;
    }
    return { ok: true as const, text, count: rows.length };
  } catch (err) {
    if (err instanceof GatewayError) {
      console.error("cash analysis gateway error", err.code, err.ids);
      if (err.httpStatus === 402)
        return { ok: false as const, error: "رصيد الذكاء الاصطناعي غير كافٍ. يرجى شحن الرصيد." };
      if (err.httpStatus === 429)
        return { ok: false as const, error: "الخدمة مشغولة حاليًا، حاول بعد قليل." };
      return { ok: false as const, error: "تعذّر إكمال التحليل، حاول مرة أخرى." };
    }
    throw err;
  }
}
