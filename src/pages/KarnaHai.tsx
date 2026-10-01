import { useState } from "react";
import { ACTIONS, DOMAINS, PEOPLE, RECORDS } from "../data/mock";
import type { ActionTemplate } from "../data/types";
import { Avatar, Icon, SectionTitle, StatusDot } from "../components/ui";

export default function KarnaHai() {
  const [active, setActive] = useState<ActionTemplate>(ACTIONS[0]);

  const eligible = RECORDS.filter((r) => r.possibleActions.includes(active.id));
  const people = PEOPLE.filter((p) => p.skills.includes(active.id));

  return (
    <div className="space-y-6">
      <SectionTitle
        title="Karna Hai — What the family can do"
        sub="Possibilities surfaced from what you already have. Pick an action to see eligible assets, the steps, and who can help."
      />

      {/* Action grid */}
      <div className="grid grid-cols-2 md:grid-cols-4 gap-3">
        {ACTIONS.map((a) => (
          <button
            key={a.id}
            onClick={() => setActive(a)}
            className={`card p-4 text-left transition-shadow hover:shadow-lift ${active.id === a.id ? "ring-2 ring-karna" : ""}`}
          >
            <div className="h-9 w-9 rounded-lg grid place-items-center bg-karna-soft text-karna-ink">
              <Icon name={verbIcon(a.verb)} className="h-4 w-4" />
            </div>
            <div className="font-semibold text-ink mt-2.5">{a.name}</div>
            <div className="text-xs text-ink-muted mt-0.5 line-clamp-2">{a.description}</div>
          </button>
        ))}
      </div>

      <div className="grid lg:grid-cols-3 gap-6">
        {/* Eligible assets */}
        <div className="lg:col-span-2 card p-5">
          <SectionTitle
            title={`Assets you can "${active.verb.toLowerCase()}"`}
            sub={`${eligible.length} eligible · applies to ${active.appliesTo.map((d) => DOMAINS.find((x) => x.id === d)?.name).join(", ")}`}
          />
          {eligible.length === 0 ? (
            <div className="text-sm text-ink-muted italic">No eligible assets for this action yet.</div>
          ) : (
            <div className="space-y-2">
              {eligible.map((r) => {
                const owner = PEOPLE.find((p) => p.id === r.owner);
                return (
                  <div key={r.id} className="flex items-center gap-3 rounded-xl border border-black/[.06] p-3 hover:bg-canvas/60">
                    <StatusDot status={r.status} />
                    <div className="flex-1 min-w-0">
                      <div className="font-semibold text-ink">{r.title}</div>
                      <div className="text-xs text-ink-muted">{r.subtitle}</div>
                    </div>
                    {r.value && <span className="pill bg-canvas text-ink hidden sm:inline-flex">{r.value}</span>}
                    {owner && <Avatar name={owner.name} color={owner.avatarColor} size={28} />}
                    <button className="btn-primary text-xs py-1.5 px-3">Start</button>
                  </div>
                );
              })}
            </div>
          )}
          {eligible.some((r) => r.status !== "healthy") && (
            <div className="mt-3 flex items-start gap-2 rounded-xl bg-warn/5 border border-warn/20 p-3 text-sm text-warn">
              <Icon name="AlertTriangle" className="h-4 w-4 mt-0.5 shrink-0" />
              Some assets have blockers (e.g. pending title or stale documents) that must be cleared before this action can complete.
            </div>
          )}
        </div>

        {/* Steps + who */}
        <div className="space-y-6">
          <div className="card p-5">
            <SectionTitle title="How it works" sub="Guided steps" />
            <ol className="space-y-2.5">
              {active.steps.map((s, i) => (
                <li key={i} className="flex items-start gap-3">
                  <span className="h-6 w-6 shrink-0 rounded-full bg-karna text-white grid place-items-center text-xs font-bold">{i + 1}</span>
                  <span className="text-sm text-ink">{s}</span>
                </li>
              ))}
            </ol>
          </div>

          <div className="card p-5">
            <SectionTitle title="Who can help (Kaun Karega)" sub={`${people.length} people match this action`} />
            <div className="space-y-2">
              {people.map((p) => (
                <div key={p.id} className="flex items-center gap-3 rounded-xl border border-black/[.06] px-3 py-2">
                  <Avatar name={p.name} color={p.avatarColor} size={32} />
                  <div className="flex-1 min-w-0">
                    <div className="font-medium text-ink text-sm truncate">{p.name}</div>
                    <div className="text-xs text-ink-muted">{p.relation}</div>
                  </div>
                  {p.trusted && <span className="pill bg-kaun-soft text-kaun-ink">Trusted</span>}
                </div>
              ))}
            </div>
          </div>
        </div>
      </div>
    </div>
  );
}

function verbIcon(verb: string): string {
  const map: Record<string, string> = {
    Sell: "Tag", Rent: "KeyRound", Pledge: "Landmark", Renew: "RefreshCw",
    Claim: "FileCheck", File: "FileText", Plan: "GitBranch", Draft: "PenLine",
  };
  return map[verb] ?? "Sparkles";
}
