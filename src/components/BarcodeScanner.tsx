import { useEffect, useRef, useState } from "react";
import { ScanLine, X, Flashlight, FlashlightOff, RotateCcw } from "lucide-react";
import { Button } from "@/components/ui/button";
import { Dialog, DialogContent, DialogHeader, DialogTitle } from "@/components/ui/dialog";

export function BarcodeScanner({ onDetected }: { onDetected: (code: string) => void }) {
  const [open, setOpen] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [torchOn, setTorchOn] = useState(false);
  const [facingMode, setFacingMode] = useState<"environment" | "user">("environment");
  const idRef = useRef(`scanner-${Math.random().toString(36).slice(2)}`);
  const onDetectedRef = useRef(onDetected);
  const scannerRef = useRef<{
    stop: () => Promise<void>;
    clear: () => void;
    getRunningTrackCameraCapabilities?: () => { torchFeature?: () => boolean };
  } | null>(null);

  useEffect(() => {
    onDetectedRef.current = onDetected;
  }, [onDetected]);

  useEffect(() => {
    if (!open) return;
    let scanner: typeof scannerRef.current = null;
    let cancelled = false;
    setError(null);
    setTorchOn(false);
    (async () => {
      try {
        const { Html5Qrcode } = await import("html5-qrcode");
        await new Promise((r) => setTimeout(r, 50));
        if (cancelled) return;
        if (!navigator.mediaDevices?.getUserMedia) {
          setError("المتصفح لا يدعم الوصول للكاميرا.");
          return;
        }
        const s = new Html5Qrcode(idRef.current);
        scanner = s;
        scannerRef.current = s;
        await s.start(
          { facingMode },
          { fps: 12, qrbox: { width: 280, height: 160 }, aspectRatio: 1.777 },
          (text) => {
            onDetectedRef.current(text);
            setOpen(false);
          },
          () => {},
        );
        if (cancelled && s.isScanning)
          s.stop()
            .then(() => s.clear())
            .catch(() => {});
      } catch (err) {
        if (!cancelled) {
          const msg = err instanceof Error ? err.message : "";
          if (
            msg.toLowerCase().includes("permission") ||
            msg.toLowerCase().includes("notallowed")
          ) {
            setError("تم رفض إذن الكاميرا. يرجى السماح بالوصول من إعدادات المتصفح.");
          } else if (
            msg.toLowerCase().includes("notfound") ||
            msg.toLowerCase().includes("no camera")
          ) {
            setError("لم يتم العثور على كاميرا. تأكد من توصيل كاميرا.");
          } else {
            setError("تعذر تشغيل الكاميرا. تأكد من منح إذن الكاميرا.");
          }
        }
      }
    })();
    return () => {
      cancelled = true;
      const s = scanner;
      if (!s) return;
      try {
        if (s.isScanning) {
          s.stop()
            .then(() => s.clear())
            .catch(() => {});
        } else {
          s.clear();
        }
      } catch {
        // scanner already stopped or never started
      }
      scannerRef.current = null;
    };
  }, [open, facingMode]);

  const toggleTorch = async () => {
    const s = scannerRef.current;
    if (!s) return;
    try {
      const track = (
        s as unknown as { getRunningTrack?: () => MediaStreamTrack | null }
      ).getRunningTrack?.();
      if (track && "applyConstraints" in track) {
        await (track as MediaStreamTrack).applyConstraints({
          advanced: [{ torch: !torchOn } as MediaTrackConstraintSet],
        });
        setTorchOn(!torchOn);
      }
    } catch {
      // torch not supported
    }
  };

  const switchCamera = () => {
    setFacingMode((f) => (f === "environment" ? "user" : "environment"));
  };

  return (
    <>
      <Button
        type="button"
        variant="secondary"
        size="icon"
        onClick={() => setOpen(true)}
        aria-label="مسح الباركود"
      >
        <ScanLine className="size-5" />
      </Button>
      <Dialog open={open} onOpenChange={setOpen}>
        <DialogContent dir="rtl">
          <DialogHeader>
            <DialogTitle>وجّه الكاميرا نحو الباركود</DialogTitle>
          </DialogHeader>
          <div id={idRef.current} className="overflow-hidden rounded-lg bg-muted min-h-64" />
          {error && (
            <div className="space-y-2">
              <p className="text-sm text-destructive">{error}</p>
              <Button
                variant="outline"
                size="sm"
                onClick={() => {
                  setError(null);
                  setOpen(false);
                  setTimeout(() => setOpen(true), 100);
                }}
              >
                <RotateCcw className="size-4" /> إعادة المحاولة
              </Button>
            </div>
          )}
          <div className="flex gap-2 justify-end">
            <Button
              variant="outline"
              size="sm"
              onClick={toggleTorch}
              aria-label="تشغيل/إيقاف الفلاش"
            >
              {torchOn ? <FlashlightOff className="size-4" /> : <Flashlight className="size-4" />}
              {torchOn ? "إيقاف الفلاش" : "تشغيل الفلاش"}
            </Button>
            <Button variant="outline" size="sm" onClick={switchCamera} aria-label="تبديل الكاميرا">
              <RotateCcw className="size-4" /> تبديل
            </Button>
            <Button variant="outline" onClick={() => setOpen(false)}>
              <X className="size-4" /> إغلاق
            </Button>
          </div>
        </DialogContent>
      </Dialog>
    </>
  );
}
