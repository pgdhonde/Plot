import { useState } from "react";
import { TRIGGERS } from "../data/mock";
import type { TriggerItem, TriggerKind } from "../data/types";
import { Icon, SectionTitle } from "../components/ui";

const KINDS: { id: TriggerKind | "all"; label: string; icon: string }[] = [
  { id: "all", label: "All triggers", icon: "CalendarClock" },
  { id: "date", label: "Dates & deadlines", icon: "Calendar" },
  { id: "condition", label: "Conditions", icon: "AlertTriangle" },
  { id: "life-event", label: "Life events", icon: "Cake" },
  { id: "continuity", label: "Continuity", icon: "Repeat" },
];

const URGENCY_ORDER = { soon: 0, upcoming: 1, future: 2 };

export default function Kab() {
  const [kind, setKind] = useState<TriggerKind | "all">("all");
  const items = TRIGGERS
    .filter((t) => kind === "all" || t.kind === kind)
    .sort((a, b) => URGENCY_ORDER[a.urgency] - URGENCY_ORDER[b.urgency]);

  return (
    <div className="space-y-6">
      <SectionTitle
        title="Kab — When the family should act"
        sub="Dates, conditions, life events and continuity checks on one timeline. Nothing important slips through."
      />

      <div className="flex flex-wrap gap-2">
        {KINDS.map((k) => (
          <button
            key={k.id}
            onClick={() => setKind(k.id)}
            className={`pill border ${kind === k.id ? "bg-ink text-white border-ink" : "bg-white text-ink-soft border-black/[.08] hover:bg-black/5"}`}
          >
            <Icon name={k.icon} className="h-3.5 w-3.5" />
            {k.label}
          </button>
        ))}
      </div>

      {/* Timeline */}
      <div className="card p-5">
        <div className="relative pl-6">
          <div className="absolute left-[9px] top-1 bottom-1 w-px bg-black/[.08]" />
          <div className="space-y-5">
            {items.map((t) => (
              <TimelineItem key={t.id} t={t} />
            ))}
          </div>
        </div>
      </div>

      {/* Continuity rehearsal callout */}
      <div className="card p-5 bg-gradient-to-br from-white to-kab-soft/40">
        <div className="flex items-start gap-4">
          <div className="h-11 w-11 rounded-xl bg-kab text-white grid place-items-center">
            <Icon name="ShieldCheck" className="h-5 w-5" />
          </div>
          <div className="flex-1">
            <h3 className="font-bold text-ink">Continuity rehearsal</h3>
            <p className="text-sm text-ink-muted mt-1 max-w-xl">
              Simulate "what if something happens tomorrow?" Walk a trusted member through accessing critical records,
              spot the gaps, and fix them before they matter.
            </p>
          </div>
          <button className="btn-primary"><Icon name="PlayCircle" className="h-4 w-4" /> Rehearse</button>
        </div>
      </div>
    </div>
  );
}

function TimelineItem({ t }: { t: TriggerItem }) {
  const urgency = {
    soon: { dot: "bg-risk", pill: "bg-risk/10 text-risk" },
    upcoming: { dot: "bg-warn", pill: "bg-warn/10 text-warn" },
    future: { dot: "bg-ink/30", pill: "bg-black/5 text-ink-muted" },
  }[t.urgency];
  const kindIcon = { date: "Calendar", condition: "AlertTriangle", "life-event": "Cake", continuity: "Repeat" }[t.kind];
  return (
    <div className="relative">
      <span className={`absolute -left-6 top-1.5 h-3.5 w-3.5 rounded-full ring-4 ring-white ${urgency.dot}`} />
      <div className="flex items-start gap-3 rounded-xl border border-black/[.06] p-3">
        <div className="h-9 w-9 rounded-lg bg-canvas grid place-items-center text-ink-soft shrink-0">
          <Icon name={kindIcon} className="h-4 w-4" />
        </div>
        <div className="flex-1 min-w-0">
          <div className="flex items-center gap-2 flex-wrap">
            <span className="font-semibold text-ink">{t.title}</span>
            <span className="pill bg-canvas text-ink-muted capitalize">{t.kind.replace("-", " ")}</span>
          </div>
          <p className="text-sm text-ink-muted mt-0.5">{t.detail}</p>
        </div>
        <span className={`pill ${urgency.pill} shrink-0`}>{t.when}</span>
      </div>
    </div>
  );
}
