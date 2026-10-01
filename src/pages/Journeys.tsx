import { useState } from "react";
import { CATEGORIES, JOURNEY_GROUPS, JOURNEYS } from "../data/mock";
import type { Journey } from "../data/types";
import { Icon, SectionTitle } from "../components/ui";

export default function Journeys() {
  const [group, setGroup] = useState<string>("all");
  const [open, setOpen] = useState<Journey | null>(null);

  const items = group === "all" ? JOURNEYS : JOURNEYS.filter((j) => j.group === group);

  return (
    <div className="space-y-6">
      <SectionTitle
        title="Life Journeys"
        sub={`Scenario-based guides across ${JOURNEY_GROUPS.length} groups. Showing ${JOURNEYS.length} of the 100 journeys in the catalogue.`}
      />

      <div className="flex flex-wrap gap-2">
        <GroupChip active={group === "all"} onClick={() => setGroup("all")} label="All" />
        {JOURNEY_GROUPS.map((g) => (
          <GroupChip key={g} active={group === g} onClick={() => setGroup(g)} label={g} />
        ))}
      </div>

      <div className="grid sm:grid-cols-2 lg:grid-cols-3 gap-3">
        {items.map((j) => (
          <button key={j.id} onClick={() => setOpen(j)} className="card p-4 text-left hover:shadow-lift transition-shadow">
            <div className="text-[11px] font-semibold uppercase tracking-wide text-ink-muted">{j.group}</div>
            <div className="font-bold text-ink mt-1">{j.title}</div>
            <div className="text-xs text-ink-muted mt-1 flex items-start gap-1.5">
              <Icon name="Zap" className="h-3.5 w-3.5 mt-0.5 shrink-0 text-kab" />
              <span>{j.trigger}</span>
            </div>
            <div className="mt-3 flex items-center gap-2 text-xs text-ink-muted">
              <Icon name="ListChecks" className="h-3.5 w-3.5" /> {j.steps.length} steps
              <span className="mx-1">·</span>
              <Icon name="Users" className="h-3.5 w-3.5" /> {j.roles.length} roles
            </div>
          </button>
        ))}
      </div>

      {open && <JourneyModal journey={open} onClose={() => setOpen(null)} />}
    </div>
  );
}

function GroupChip({ active, onClick, label }: { active: boolean; onClick: () => void; label: string }) {
  return (
    <button
      onClick={onClick}
      className={`pill border ${active ? "bg-ink text-white border-ink" : "bg-white text-ink-soft border-black/[.08] hover:bg-black/5"}`}
    >
      {label}
    </button>
  );
}

function JourneyModal({ journey, onClose }: { journey: Journey; onClose: () => void }) {
  return (
    <div className="fixed inset-0 z-40 grid place-items-center p-4">
      <div className="absolute inset-0 bg-black/40" onClick={onClose} />
      <div className="relative w-full max-w-lg card p-6 animate-[fadeIn_.2s_ease]">
        <div className="flex items-start justify-between">
          <div>
            <div className="text-[11px] font-semibold uppercase tracking-wide text-ink-muted">{journey.group}</div>
            <h3 className="text-xl font-extrabold text-ink mt-0.5">{journey.title}</h3>
          </div>
          <button className="btn-ghost" onClick={onClose}><Icon name="X" className="h-5 w-5" /></button>
        </div>

        <div className="mt-3 flex items-start gap-2 rounded-xl bg-kab-soft/60 p-3 text-sm text-kab-ink">
          <Icon name="Zap" className="h-4 w-4 mt-0.5 shrink-0" /> Triggered when: {journey.trigger}
        </div>

        <div className="mt-4">
          <div className="text-xs font-semibold text-ink-muted uppercase tracking-wide mb-2">Steps</div>
          <ol className="space-y-2">
            {journey.steps.map((s, i) => (
              <li key={i} className="flex items-start gap-3">
                <span className="h-6 w-6 shrink-0 rounded-full bg-ink text-white grid place-items-center text-xs font-bold">{i + 1}</span>
                <span className="text-sm text-ink">{s}</span>
              </li>
            ))}
          </ol>
        </div>

        <div className="mt-4 grid grid-cols-2 gap-3">
          <div>
            <div className="text-xs font-semibold text-ink-muted uppercase tracking-wide mb-1.5">Categories (Kya Hai)</div>
            <div className="flex flex-wrap gap-1">
              {journey.categories.map((c) => (
                <span key={c} className="pill bg-kya-soft text-kya-ink">{CATEGORIES.find((x) => x.id === c)?.name ?? c}</span>
              ))}
            </div>
          </div>
          <div>
            <div className="text-xs font-semibold text-ink-muted uppercase tracking-wide mb-1.5">Roles (Kaun Karega)</div>
            <div className="flex flex-wrap gap-1">
              {journey.roles.map((r) => (
                <span key={r} className="pill bg-kaun-soft text-kaun-ink">{r}</span>
              ))}
            </div>
          </div>
        </div>

        <button className="btn-primary w-full mt-5"><Icon name="PlayCircle" className="h-4 w-4" /> Start this journey</button>
      </div>
    </div>
  );
}
