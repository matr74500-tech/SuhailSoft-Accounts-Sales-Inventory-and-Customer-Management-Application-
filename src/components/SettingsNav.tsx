import { Link } from "@tanstack/react-router";
import {
  Building2,
  Settings,
  ShoppingCart,
  Printer,
  Users,
  Palette,
  Clock,
  ScanBarcode,
  Share2,
  DatabaseBackup,
  type LucideIcon,
} from "lucide-react";
import { Button } from "@/components/ui/button";
import { useAuth } from "@/lib/use-auth";
import { pageForPath } from "@/lib/permissions";

type SettingsPath =
  | "/settings_establishment"
  | "/settings"
  | "/users"
  | "/settings_sales"
  | "/sales_settings"
  | "/ui_theme"
  | "/system_timezone"
  | "/scanner_settings"
  | "/share_settings"
  | "/backup";

const GROUPS: { title: string; items: { to: SettingsPath; label: string; icon: LucideIcon }[] }[] =
  [
    {
      title: "الشركة",
      items: [
        { to: "/settings_establishment", label: "بيانات المنشأة", icon: Building2 },
        { to: "/settings", label: "الإعدادات العامة", icon: Settings },
      ],
    },
    {
      title: "المستخدمون والصلاحيات",
      items: [{ to: "/users", label: "المستخدمون والصلاحيات", icon: Users }],
    },
    {
      title: "المبيعات والطباعة",
      items: [
        { to: "/settings_sales", label: "إعدادات البيع", icon: ShoppingCart },
        { to: "/sales_settings", label: "المبيعات والطباعة", icon: Printer },
      ],
    },
    {
      title: "النظام",
      items: [
        { to: "/ui_theme", label: "الشكل", icon: Palette },
        { to: "/system_timezone", label: "التوقيت", icon: Clock },
        { to: "/scanner_settings", label: "ماسح الباركود", icon: ScanBarcode },
        { to: "/share_settings", label: "المشاركة", icon: Share2 },
        { to: "/backup", label: "النسخ الاحتياطي", icon: DatabaseBackup },
      ],
    },
  ];

export function SettingsNav({ current }: { current: SettingsPath }) {
  const { canPage } = useAuth();
  const groups = GROUPS.map((g) => ({
    ...g,
    items: g.items.filter((i) => canPage(pageForPath(i.to))),
  })).filter((g) => g.items.length > 0);
  return (
    <nav aria-label="أقسام الإعدادات" className="mb-5 space-y-3 border-b pb-4 print:hidden">
      <div className="text-sm font-bold text-muted-foreground">مركز الإعدادات</div>
      <div className="flex gap-4 overflow-x-auto pb-1">
        {groups.map((g) => (
          <div key={g.title} className="shrink-0 space-y-1.5">
            <div className="text-xs font-bold text-muted-foreground">{g.title}</div>
            <div className="flex gap-2">
              {g.items.map((i) => (
                <Button
                  key={i.to}
                  asChild
                  size="sm"
                  variant={i.to === current ? "default" : "outline"}
                >
                  <Link to={i.to} aria-current={i.to === current ? "page" : undefined}>
                    <i.icon />
                    {i.label}
                  </Link>
                </Button>
              ))}
            </div>
          </div>
        ))}
      </div>
    </nav>
  );
}
