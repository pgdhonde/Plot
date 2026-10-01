import type { ReactNode } from "react";
import { ICONS, FallbackIcon } from "./icons";
import type { RecordStatus } from "../data/types";

export function Icon({ name, className }: { name: string; className?: string }) {
  const Cmp = ICONS[name] ?? FallbackIcon;
  return <Cmp className={className} />;
}

export function SectionTitle({ title, sub, action }: { title: string; sub?: string; action?: ReactNode }) {
  return (
    <div className="flex items-end justify-between gap-4 mb-4">
      <div>
        <h2 className="text-lg font-bold text-ink">{title}</h2>
        {sub && <p className="text-sm text-ink-muted mt-0.5">{sub}</p>}
      </div>
      {action}
    </div>
  );
}

export function StatusDot({ status }: { status: RecordStatus }) {
  const map: Record<RecordStatus, string> = {
    healthy: "bg-good",
    attention: "bg-warn",
    risk: "bg-risk",
  };
  return <span className={`inline-block h-2.5 w-2.5 rounded-full ${map[status]}`} />;
}

export function StatusPill({ status }: { status: RecordStatus }) {
  const map: Record<RecordStatus, { cls: string; label: string }> = {
    healthy: { cls: "bg-good/10 text-good", label: "Healthy" },
    attention: { cls: "bg-warn/10 text-warn", label: "Needs attention" },
    risk: { cls: "bg-risk/10 text-risk", label: "At risk" },
  };
  const s = map[status];
  return <span className={`pill ${s.cls}`}><StatusDot status={status} />{s.label}</span>;
}

export function LayerBadge({ layer }: { layer: "kya" | "karna" | "kaun" | "kab" }) {
  const map = {
    kya: { cls: "bg-kya-soft text-kya-ink", label: "Kya Hai" },
    karna: { cls: "bg-karna-soft text-karna-ink", label: "Karna Hai" },
    kaun: { cls: "bg-kaun-soft text-kaun-ink", label: "Kaun Karega" },
    kab: { cls: "bg-kab-soft text-kab-ink", label: "Kab" },
  } as const;
  const s = map[layer];
  return <span className={`pill ${s.cls}`}>{s.label}</span>;
}

export function Progress({ value, tone = "ink" }: { value: number; tone?: "ink" | "good" | "warn" | "risk" }) {
  const bar =
    tone === "good" ? "bg-good" : tone === "warn" ? "bg-warn" : tone === "risk" ? "bg-risk" : "bg-ink";
  return (
    <div className="h-2 w-full rounded-full bg-black/[.06] overflow-hidden">
      <div className={`h-full rounded-full ${bar}`} style={{ width: `${value}%` }} />
    </div>
  );
}

export function ScoreRing({ value, size = 120, label }: { value: number; size?: number; label?: string }) {
  const stroke = 10;
  const r = (size - stroke) / 2;
  const c = 2 * Math.PI * r;
  const dash = (value / 100) * c;
  const tone = value >= 80 ? "#16a34a" : value >= 60 ? "#d97706" : "#dc2626";
  return (
    <div className="relative inline-flex items-center justify-center" style={{ width: size, height: size }}>
      <svg width={size} height={size} className="-rotate-90">
        <circle cx={size / 2} cy={size / 2} r={r} fill="none" stroke="#ece9e3" strokeWidth={stroke} />
        <circle
          cx={size / 2}
          cy={size / 2}
          r={r}
          fill="none"
          stroke={tone}
          strokeWidth={stroke}
          strokeLinecap="round"
          strokeDasharray={`${dash} ${c}`}
        />
      </svg>
      <div className="absolute text-center">
        <div className="text-2xl font-extrabold text-ink">{value}</div>
        {label && <div className="text-[10px] uppercase tracking-wide text-ink-muted">{label}</div>}
      </div>
    </div>
  );
}

export function Avatar({ name, color, size = 36 }: { name: string; color: string; size?: number }) {
  const initials = name.split(" ").slice(0, 2).map((w) => w[0]).join("");
  return (
    <div
      className={`inline-flex items-center justify-center rounded-full text-white font-semibold ${color}`}
      style={{ width: size, height: size, fontSize: size * 0.38 }}
    >
      {initials}
    </div>
  );
}

export function EmptyHint({ children }: { children: ReactNode }) {
  return <div className="text-sm text-ink-muted italic">{children}</div>;
}
