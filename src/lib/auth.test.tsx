import { act, render, screen } from "@testing-library/react";
import { describe, expect, it, vi } from "vitest";
import { AuthProvider } from "./auth";
import { useAuth } from "@/lib/use-auth";

const mocks = vi.hoisted(() => ({ getSession: vi.fn() }));
vi.mock("@/integrations/supabase/client", () => ({
  supabase: {
    auth: {
      getSession: mocks.getSession,
      onAuthStateChange: () => ({ data: { subscription: { unsubscribe: vi.fn() } } }),
    },
  },
}));
vi.mock("@/lib/offline/inventory-cache", () => ({ wipeInventoryCache: vi.fn() }));

function SessionStatus() {
  const { loading, session } = useAuth();
  return <output>{loading ? "pending" : session ? "signed-in" : "signed-out"}</output>;
}

describe("Auth session initialization", () => {
  it("does not report signed out before the initial session lookup resolves", async () => {
    let finish: ((value: { data: { session: null } }) => void) | undefined;
    mocks.getSession.mockReturnValue(
      new Promise<{ data: { session: null } }>((resolve) => {
        finish = resolve;
      }),
    );
    render(
      <AuthProvider>
        <SessionStatus />
      </AuthProvider>,
    );
    expect(screen.getByRole("status")).toHaveTextContent("pending");
    const resolveSession = finish;
    if (!resolveSession) throw new Error("Session lookup was not started");
    await act(async () => resolveSession({ data: { session: null } }));
    expect(screen.getByRole("status")).toHaveTextContent("signed-out");
  });
});
