import { readFile } from "node:fs/promises";
import path from "node:path";
import { afterEach, describe, expect, it, vi } from "vitest";
import { createInvoicePdf } from "./invoice-pdf";

vi.mock("@/assets/fonts/DejaVuSans.ttf?url", () => ({ default: "/font.ttf" }));
afterEach(() => vi.unstubAllGlobals());

function readBlob(blob: Blob): Promise<ArrayBuffer> {
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(reader.result as ArrayBuffer);
    reader.onerror = () => reject(reader.error);
    reader.readAsArrayBuffer(blob);
  });
}

describe("invoice PDF", () => {
  it("embeds an Arabic font and paginates a long invoice", async () => {
    const font = await readFile(path.resolve("src/assets/fonts/DejaVuSans.ttf"));
    vi.stubGlobal(
      "fetch",
      vi
        .fn()
        .mockResolvedValue({
          ok: true,
          arrayBuffer: async () =>
            font.buffer.slice(font.byteOffset, font.byteOffset + font.byteLength),
        }),
    );
    const items = Array.from({ length: 80 }, (_, index) => ({
      name: `صنف ${index + 1} TEST`,
      quantity: 2,
      unitPrice: 100,
      total: 200,
    }));
    const pdf = await createInvoicePdf({
      number: "INV-123",
      date: "11/12/2026",
      customer: "عميل تجريبي",
      businessName: "مؤسسة تجريبية",
      items,
      subtotal: 16000,
      discount: 100,
      tax: 50,
      total: 15950,
    });
    const bytes = await readBlob(pdf);
    const raw = new TextDecoder("latin1").decode(bytes);
    expect(pdf.type).toBe("application/pdf");
    expect(raw.startsWith("%PDF-")).toBe(true);
    expect(Number(raw.match(/\/Count\s+(\d+)/)?.[1])).toBeGreaterThan(1);
    expect(raw).toContain("/FontFile2");
  });
});
