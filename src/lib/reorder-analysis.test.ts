import { describe, expect, it } from "vitest";
import { MAX_REORDER_ROWS, buildReorderRows } from "./reorder-analysis";

const product = (id: string, level = 0, qty = 0) => ({
  id,
  name: `صنف ${id}`,
  code: id,
  unit: "حبة",
  reorder_level: level,
  reorder_qty: qty,
});

describe("reorder assistant input rows", () => {
  it("sums stock across warehouses and sales across invoice lines", () => {
    const rows = buildReorderRows(
      [product("a", 10, 50)],
      [
        { product_id: "a", quantity: 3 },
        { product_id: "a", quantity: 4 },
      ],
      [
        { product_id: "a", quantity: 2 },
        { product_id: "a", quantity: 5 },
      ],
      [{ product_id: "a", quantity: 50 }],
    );
    expect(rows).toEqual([
      {
        name: "صنف a",
        unit: "حبة",
        stock: 7,
        reorderLevel: 10,
        reorderQty: 50,
        sold: 7,
        pendingReorder: 50,
      },
    ]);
  });
  it("leaves out items that are neither low nor sold", () => {
    const rows = buildReorderRows(
      [product("idle", 5), product("nolevel"), product("low", 5), product("sold", 5)],
      [
        { product_id: "idle", quantity: 20 },
        { product_id: "nolevel", quantity: 0 },
        { product_id: "low", quantity: 5 },
        { product_id: "sold", quantity: 20 },
      ],
      [{ product_id: "sold", quantity: 1 }],
      [],
    );
    expect(rows.map((r) => r.name)).toEqual(["صنف low", "صنف sold"]);
  });
  it("puts low items first, then best sellers, and caps the list", () => {
    const many = Array.from({ length: MAX_REORDER_ROWS + 20 }, (_, i) => product(`p${i}`));
    const rows = buildReorderRows(
      [...many, product("low", 5)],
      many.map((p) => ({ product_id: p.id, quantity: 100 })),
      many.map((p, i) => ({ product_id: p.id, quantity: i + 1 })),
      [],
    );
    expect(rows).toHaveLength(MAX_REORDER_ROWS);
    expect(rows[0]?.name).toBe("صنف low");
    expect(rows[1]?.sold).toBe(MAX_REORDER_ROWS + 20);
  });
  it("falls back to the code when the name is hidden from the employee", () => {
    const rows = buildReorderRows(
      [{ ...product("x", 5), name: null }],
      [],
      [],
      [],
    );
    expect(rows[0]?.name).toBe("x");
  });
});
