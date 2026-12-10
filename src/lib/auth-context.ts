import { createContext } from "react";

type AuthState = import("./auth").AuthState;

export const Ctx = createContext<AuthState | null>(null);
