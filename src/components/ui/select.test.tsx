import { fireEvent, render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "./select";

describe("optional selections", () => {
  it("accepts the existing empty cash option without a runtime error", () => {
    render(
      <Select value="">
        <SelectTrigger>
          <SelectValue />
        </SelectTrigger>
        <SelectContent>
          <SelectItem value="">نقدي</SelectItem>
          <SelectItem value="customer-1">عميل</SelectItem>
        </SelectContent>
      </Select>,
    );
    expect(screen.getByRole("combobox").textContent).toContain("نقدي");
  });
  it("preserves the original empty value when clearing a selection", async () => {
    const change = vi.fn();
    render(
      <Select defaultOpen value="customer-1" onValueChange={change}>
        <SelectTrigger>
          <SelectValue />
        </SelectTrigger>
        <SelectContent>
          <SelectItem value="">نقدي</SelectItem>
          <SelectItem value="customer-1">عميل</SelectItem>
        </SelectContent>
      </Select>,
    );
    fireEvent.keyDown(screen.getByRole("option", { name: "نقدي" }), { key: "Enter" });
    expect(change).toHaveBeenCalledWith("");
  });
});
