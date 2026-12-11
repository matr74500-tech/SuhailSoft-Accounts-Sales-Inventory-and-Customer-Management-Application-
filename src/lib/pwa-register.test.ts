import { afterEach, describe, expect, it, vi } from "vitest";
import { registerServiceWorker } from "./pwa-register";

afterEach(() => {
  Reflect.deleteProperty(navigator, "serviceWorker");
  window.history.replaceState(null, "", "/");
  vi.restoreAllMocks();
  vi.unstubAllGlobals();
  vi.unstubAllEnvs();
});

describe("service worker registration", () => {
  it("registers after the page has already finished loading", async () => {
    vi.stubEnv("PROD", true);
    vi.spyOn(document, "readyState", "get").mockReturnValue("complete");
    const register = vi.fn().mockResolvedValue({ scope: "http://localhost/" });
    const cache = {
      match: vi.fn().mockResolvedValue(undefined),
      add: vi.fn().mockResolvedValue(undefined),
    };
    vi.stubGlobal("caches", { open: vi.fn().mockResolvedValue(cache) });
    Object.defineProperty(navigator, "serviceWorker", { configurable: true, value: { register } });
    registerServiceWorker();
    await vi.waitFor(() => expect(cache.add).toHaveBeenCalledWith(window.location.pathname));
    expect(register).toHaveBeenCalledWith("/sw.js", { scope: "/" });
  });

  it("registers once when the load event occurs later", async () => {
    vi.stubEnv("PROD", true);
    vi.spyOn(document, "readyState", "get").mockReturnValue("loading");
    const register = vi.fn().mockResolvedValue({ scope: "http://localhost/" });
    vi.stubGlobal("caches", {
      open: vi.fn().mockResolvedValue({ match: vi.fn().mockResolvedValue(true) }),
    });
    Object.defineProperty(navigator, "serviceWorker", { configurable: true, value: { register } });
    registerServiceWorker();
    expect(register).not.toHaveBeenCalled();
    window.dispatchEvent(new Event("load"));
    window.dispatchEvent(new Event("load"));
    await vi.waitFor(() => expect(register).toHaveBeenCalledTimes(1));
  });

  it("unregisters only this app's worker when offline support is disabled", async () => {
    vi.stubEnv("PROD", true);
    vi.spyOn(document, "readyState", "get").mockReturnValue("complete");
    window.history.replaceState(null, "", "/?sw=off");
    const unregister = vi.fn().mockResolvedValue(true);
    const otherUnregister = vi.fn();
    const getRegistrations = vi.fn().mockResolvedValue([
      { active: { scriptURL: new URL("/sw.js", window.location.origin).href }, unregister },
      {
        active: { scriptURL: new URL("/other.js", window.location.origin).href },
        unregister: otherUnregister,
      },
    ]);
    Object.defineProperty(navigator, "serviceWorker", {
      configurable: true,
      value: { getRegistrations },
    });
    registerServiceWorker();
    await vi.waitFor(() => expect(unregister).toHaveBeenCalledTimes(1));
    expect(otherUnregister).not.toHaveBeenCalled();
  });
});
