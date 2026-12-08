import { describe, expect, it } from "vitest";
import { unitFactor, unitsForProduct } from "./product-units";

describe("product units", () => {
  it("uses the fixed factors", () => {
    const p = { pack_capacity: 1 };
    expect(unitFactor(p, "حبة")).toBe(1);
    expect(unitFactor(p, "نص شدة")).toBe(5);
    expect(unitFactor(p, "نص درزن")).toBe(6);
    expect(unitFactor(p, "شدة")).toBe(10);
    expect(unitFactor(p, "درزن")).toBe(12);
  });
  it("adds carton units only when pack size is set", () => {
    expect(unitsForProduct({ pack_capacity: 1 }).some((u) => u.name === "كرتون")).toBe(false);
    expect(unitFactor({ pack_capacity: 24 }, "كرتون")).toBe(24);
    expect(unitFactor({ pack_capacity: 24 }, "نص كرتون")).toBe(12);
  });
});
