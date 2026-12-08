import { QueryClient } from "@tanstack/react-query";
import { createRouter } from "@tanstack/react-router";
import { describe, expect, it } from "vitest";
import { routeTree } from "@/routeTree.gen";
import {
  DASHBOARD_SHORTCUTS,
  availableDashboardShortcuts,
  resolveSavedShortcuts,
} from "./dashboard-shortcuts";

describe("dashboard shortcut destinations", () => {
  it.each(DASHBOARD_SHORTCUTS)("resolves $id to its actual content page", (shortcut) => {
    const router = createRouter({ routeTree, context: { queryClient: new QueryClient() } });
    expect(router.matchRoutes(shortcut.to).at(-1)?.pathname).toBe(shortcut.to);
  });
  it("keeps account page permissions when selecting shortcuts", () => {
    const shortcuts = availableDashboardShortcuts((page) => page === "sales");
    expect(shortcuts.map((shortcut) => shortcut.to)).toContain("/sales/quick");
    expect(shortcuts.some((shortcut) => shortcut.to.startsWith("/accounting/"))).toBe(false);
    expect(availableDashboardShortcuts(() => false)).toEqual([]);
  });
  it("excludes broken saved destinations without discarding valid favorites", () => {
    const rows = [
      { id: "ok", label: "Favorite", page_path: "/purchases", icon: "Truck" },
      { id: "broken", label: "Broken", page_path: "/nonexistent", icon: "Truck" },
    ];
    expect(resolveSavedShortcuts(rows, () => true).map((shortcut) => shortcut.id)).toEqual(["ok"]);
    expect(resolveSavedShortcuts(rows, () => false)).toEqual([]);
  });
  it("opens the supported receipt and payment flows instead of an unrelated cash page", () => {
    expect(DASHBOARD_SHORTCUTS.find((shortcut) => shortcut.id === "receipt")?.search).toEqual({
      voucher: "receipt",
    });
    expect(DASHBOARD_SHORTCUTS.find((shortcut) => shortcut.id === "payment")?.search).toEqual({
      voucher: "payment",
    });
  });
});
