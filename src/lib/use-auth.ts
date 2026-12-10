import { useContext } from "react";
import { Ctx } from "./auth-context";

export function useAuth() {
  const c = useContext(Ctx);
  if (!c) throw new Error("useAuth must be used inside AuthProvider");
  return c;
}
