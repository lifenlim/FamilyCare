"use client";

import { AlertTriangle } from "lucide-react";
import { ACCENT_SOLID } from "@/components/ui/accent";
import { daysOfSupply, isRunningLow, type Medication } from "@/lib/types";
import { useLocale } from "@/lib/i18n/LocaleProvider";

// At or under this many days left the reminder is urgent (red); anything
// earlier inside the caretaker's chosen window is a calmer heads-up (amber).
const URGENT_DAYS = 3;

export function LowStockBanner({ medications }: { medications: Medication[] }) {
  const { dictionary } = useLocale();
  // Soonest-to-run-out first, so the most pressing one leads.
  const lowMeds = medications
    .filter(isRunningLow)
    .sort((a, b) => (daysOfSupply(a) ?? 0) - (daysOfSupply(b) ?? 0));
  if (lowMeds.length === 0) return null;

  return (
    <div className="flex flex-col gap-3">
      {lowMeds.map((med) => {
        const days = daysOfSupply(med);
        const urgent = days !== null && days <= URGENT_DAYS;
        return (
          <div
            key={med.id}
            className={`flex items-center gap-2 rounded-xl border-2 px-4 py-3 sm:gap-3 ${
              urgent
                ? "border-danger bg-danger/10"
                : "border-warning-border bg-warning-bg"
            }`}
          >
            <span
              className={`flex h-9 w-9 shrink-0 items-center justify-center rounded-full sm:h-12 sm:w-12 ${
                urgent ? ACCENT_SOLID.danger : ACCENT_SOLID.warn
              }`}
              aria-hidden="true"
            >
              <AlertTriangle className="h-4 w-4 sm:h-6 sm:w-6" />
            </span>
            <div>
              <p className="text-base font-extrabold text-foreground sm:text-xl">
                {dictionary.forYou.lowStockTitle(med.name)}
              </p>
              {days !== null && (
                <p className="text-sm text-foreground/80">
                  {dictionary.forYou.lowStockDetail(Math.floor(days))}
                </p>
              )}
            </div>
          </div>
        );
      })}
    </div>
  );
}
