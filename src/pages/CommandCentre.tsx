import { Link } from "react-router-dom";
import { BILLS, DECISIONS, FAMILY, LAYERS, PRIORITIES, TRIGGERS } from "../data/mock";
import { Icon, LayerBadge, ScoreRing, SectionTitle } from "../components/ui";

export default function CommandCentre() {
  const dueBills = BILLS.filter((b) => b.status === "due" || b.status === "overdue");
  const soon = TRIGGERS.filter((t) => t.urgency === "soon");

  return (
    <div className="space-y-6">
      {/* Hero */}
      <div className="card p-5 lg:p-6">
        <div className="flex flex-col lg:flex-row gap-6 lg:items-center">
          <div className="flex-1">
            <div className="text-sm text-ink-muted">Good morning, Rajesh</div>
            <h1 className="text-2xl font-extrabold text-ink mt-1">{FAMILY.name}</h1>
            <p className="text-sm text-ink-muted mt-1">{FAMILY.tagline}</p>
            <div className="mt-4 flex flex-wrap gap-2">
              <Stat label="Members" value={`${FAMILY.members}`} icon="Users" />
              <Stat label="Households" value="2" icon="Home" />
              <Stat label="Open decisions" value={`${DECISIONS.length}`} icon="GitBranch" />
              <Stat label="Due this week" value={`${dueBills.length} bills`} icon="Receipt" />
            </div>
          </div>
          <div className="flex items-center gap-5 lg:border-l lg:pl-6 border-black/[.06]">
            <ScoreRing value={FAMILY.readiness} label="Readiness" />
            <div className="max-w-[200px]">
              <div className="font-semibold text-ink">Family readiness</div>
              <p className="text-sm text-ink-muted mt-1">
                Strong on compliance, weakest on continuity. 2 critical items need you.
              </p>
              <Link to="/readiness" className="btn-ghost mt-2 -ml-2 text-ink">
                See breakdown <Icon name="ArrowRight" className="h-4 w-4" />
              </Link>
            </div>
          </div>
        </div>
      </div>

      {/* Four layers quick entry */}
      <div className="grid grid-cols-2 lg:grid-cols-4 gap-3">
        {LAYERS.map((l) => (
          <Link
            key={l.id}
            to={l.id === "kya" ? "/kya-hai" : l.id === "karna" ? "/karna-hai" : l.id === "kaun" ? "/kaun-karega" : "/kab"}
            className={`card p-4 hover:shadow-lift transition-shadow`}
          >
            <div className={`inline-flex items-center gap-2 ${l.accent}`}>
              <span className={`h-2.5 w-2.5 rounded-full ${l.dot}`} />
              <span className="font-bold">{l.name}</span>
            </div>
            <div className="text-sm text-ink mt-2 font-medium">{l.q}</div>
            <div className="text-xs text-ink-muted mt-1">{l.role}</div>
          </Link>
        ))}
      </div>

      <div className="grid lg:grid-cols-3 gap-6">
        {/* Priority queue */}
        <div className="lg:col-span-2 card p-5">
          <SectionTitle title="Priority queue" sub="What needs your attention, ranked by continuity impact" />
          <div className="space-y-2">
            {PRIORITIES.map((p) => (
              <div key={p.id} className="flex items-start gap-3 rounded-xl border border-black/[.06] p-3 hover:bg-canvas/60">
                <span
                  className={`mt-1 h-2.5 w-2.5 rounded-full ${
                    p.severity === "risk" ? "bg-risk" : p.severity === "warn" ? "bg-warn" : "bg-ink/30"
                  }`}
                />
                <div className="flex-1 min-w-0">
                  <div className="flex items-center gap-2 flex-wrap">
                    <span className="font-semibold text-ink">{p.title}</span>
                    <LayerBadge layer={p.layer} />
                  </div>
                  <p className="text-sm text-ink-muted mt-0.5">{p.detail}</p>
                </div>
                <div className="text-right shrink-0">
                  <div className="text-xs font-semibold text-ink">{p.due}</div>
                  <button className="btn-ghost text-ink mt-1 text-xs">Resolve</button>
                </div>
              </div>
            ))}
          </div>
        </div>

        {/* Decisions */}
        <div className="card p-5">
          <SectionTitle title="Open decisions" sub="Family choices in flight" />
          <div className="space-y-3">
            {DECISIONS.map((d) => (
              <div key={d.id} className="rounded-xl border border-black/[.06] p-3">
                <div className="flex items-center justify-between gap-2">
                  <span className="font-semibold text-ink text-sm">{d.title}</span>
                  <LayerBadge layer={d.layer} />
                </div>
                <p className="text-xs text-ink-muted mt-1">{d.context}</p>
                <div className="mt-2 flex flex-wrap gap-1.5">
                  {d.options.map((o) => (
                    <span key={o} className="pill bg-canvas text-ink-soft border border-black/[.06]">{o}</span>
                  ))}
                </div>
                <div className="text-[11px] text-ink-muted mt-2 flex items-center gap-1">
                  <Icon name="Clock" className="h-3.5 w-3.5" /> Waiting on {d.waitingOn}
                </div>
              </div>
            ))}
          </div>
        </div>
      </div>

      <div className="grid lg:grid-cols-2 gap-6">
        {/* Bills */}
        <div className="card p-5">
          <SectionTitle title="Bills & payments" sub="Upcoming and recurring" action={<Link to="/kab" className="btn-ghost text-ink text-sm">Calendar <Icon name="ArrowRight" className="h-4 w-4" /></Link>} />
          <div className="space-y-2">
            {BILLS.map((b) => (
              <div key={b.id} className="flex items-center gap-3 rounded-xl border border-black/[.06] px-3 py-2.5">
                <Icon name="Receipt" className="h-5 w-5 text-ink-muted" />
                <div className="flex-1 min-w-0">
                  <div className="font-medium text-ink text-sm truncate">{b.name}</div>
                  <div className="text-xs text-ink-muted">{b.category} · due {b.due}</div>
                </div>
                <div className="font-semibold text-ink text-sm">{b.amount}</div>
                <BillStatus status={b.status} autopay={b.autopay} />
              </div>
            ))}
          </div>
        </div>

        {/* Soon triggers */}
        <div className="card p-5">
          <SectionTitle title="Happening soon" sub="Time & condition triggers (Kab)" action={<Link to="/kab" className="btn-ghost text-ink text-sm">Timeline <Icon name="ArrowRight" className="h-4 w-4" /></Link>} />
          <div className="space-y-2">
            {soon.map((t) => (
              <div key={t.id} className="flex items-start gap-3 rounded-xl border border-black/[.06] p-3">
                <div className="h-9 w-9 rounded-lg bg-kab-soft text-kab-ink grid place-items-center">
                  <Icon name={t.kind === "date" ? "Calendar" : t.kind === "condition" ? "AlertTriangle" : "Repeat"} className="h-4 w-4" />
                </div>
                <div className="flex-1 min-w-0">
                  <div className="font-semibold text-ink text-sm">{t.title}</div>
                  <p className="text-xs text-ink-muted mt-0.5">{t.detail}</p>
                </div>
                <span className="pill bg-kab-soft text-kab-ink shrink-0">{t.when}</span>
              </div>
            ))}
          </div>
        </div>
      </div>
    </div>
  );
}

function Stat({ label, value, icon }: { label: string; value: string; icon: string }) {
  return (
    <div className="inline-flex items-center gap-2 rounded-xl bg-canvas px-3 py-2">
      <Icon name={icon} className="h-4 w-4 text-ink-muted" />
      <span className="font-bold text-ink">{value}</span>
      <span className="text-xs text-ink-muted">{label}</span>
    </div>
  );
}

function BillStatus({ status, autopay }: { status: string; autopay: boolean }) {
  const map: Record<string, string> = {
    due: "bg-warn/10 text-warn",
    overdue: "bg-risk/10 text-risk",
    scheduled: "bg-kya-soft text-kya-ink",
    paid: "bg-good/10 text-good",
  };
  return (
    <span className={`pill ${map[status]} shrink-0`}>
      {autopay && <Icon name="Repeat" className="h-3 w-3" />}
      {status}
    </span>
  );
}
