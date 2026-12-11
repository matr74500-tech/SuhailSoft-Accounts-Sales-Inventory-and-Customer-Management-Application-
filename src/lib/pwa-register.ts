const APP_SW_PATH = "/sw.js";
const PROJECT_ID = "6a184124-d197-4ae0-96e1-bcbd6404ef7e";

function isLovablePreview(hostname: string): boolean {
  const previewLabel = /^(?:id-preview|preview)(?:-[a-z0-9]+)?--.+$/;
  const previewDomain = /\.(?:lovable\.app|gpt-eng\.com|gptengineer\.run)$/.test(hostname);
  if (previewDomain && previewLabel.test(hostname.split(".")[0] ?? "")) return true;

  return [".lovable.app", ".gpt-eng.com", ".gptengineer.run"].some(
    (suffix) => hostname === `project--${PROJECT_ID}-dev${suffix}`,
  );
}

function shouldRefuseRegistration(): boolean {
  if (!import.meta.env.PROD) return true;
  if (window.self !== window.top) return true;
  const hostname = window.location.hostname.toLowerCase();
  if (isLovablePreview(hostname)) return true;
  if (
    hostname === "lovableproject.com" ||
    hostname.endsWith(".lovableproject.com") ||
    hostname === "lovableproject-dev.com" ||
    hostname.endsWith(".lovableproject-dev.com") ||
    hostname === "beta.lovable.dev" ||
    hostname.endsWith(".beta.lovable.dev")
  ) {
    return true;
  }
  return new URLSearchParams(window.location.search).get("sw") === "off";
}

async function unregisterAppWorkers(): Promise<void> {
  if (!("serviceWorker" in navigator)) return;
  const registrations = await navigator.serviceWorker.getRegistrations();
  await Promise.all(
    registrations
      .filter((registration) => {
        const worker = registration.active ?? registration.waiting ?? registration.installing;
        return worker?.scriptURL === new URL(APP_SW_PATH, window.location.origin).href;
      })
      .map((registration) => registration.unregister()),
  );
}

async function registerAppWorker(): Promise<void> {
  if (!("serviceWorker" in navigator)) return;
  const registration = await navigator.serviceWorker.register(APP_SW_PATH, { scope: "/" });
  const runtimeCacheName = `workbox-runtime-${registration.scope}`;
  const cache = await caches.open(runtimeCacheName);
  if (!(await cache.match(window.location.pathname))) {
    await cache.add(window.location.pathname).catch(() => undefined);
  }
}

/** The app's only service-worker registrar. Preview, development and iframe contexts stay offline-disabled. */
export function registerServiceWorker(): void {
  if (typeof window === "undefined") return;
  const register = () => {
    if (shouldRefuseRegistration()) {
      void unregisterAppWorkers().catch(() => undefined);
      return;
    }
    void registerAppWorker().catch((error) => {
      console.error("Offline support could not be enabled", error);
    });
  };
  if (document.readyState === "complete") register();
  else window.addEventListener("load", register, { once: true });
}
