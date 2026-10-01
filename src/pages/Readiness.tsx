import { FAMILY, READINESS } from "../data/mock";
import { Icon, Progress, ScoreRing, SectionTitle } from "../components/ui";

export default function Readiness() {
  const avg = Math.round(READINESS.reduce((n, d) => n + d.score, 0) / READINESS.length);
  const weakest = [...READINESS].sort((a, b) => a.score - b.score)[0];

  return (
    <div className="space-y-6">
      <SectionTitle
        title="Readiness & Insights"
        sub="Explainable continuity scores across 5 dimensions. Every number traces back to the records that drive it."
      />

      <div className="grid lg:grid-cols-3 gap-6">
        <div className="card p-6 flex flex-col items-center text-center">
          <ScoreRing value={FAMILY.readiness} size={150} label="Overall" />
          <div className="font-bold text-ink mt-3">Family readiness</div>
          <p className="text-sm text-ink-muted mt-1">Composite of all 5 dimensions ({avg} avg).</p>
          <div className="mt-3 flex items-start gap-2 rounded-xl bg-warn/5 border border-warn/20 p-3 text-sm text-warn text-left">
            <Icon name="AlertTriangle" className="h-4 w-4 mt-0.5 shrink-0" />
            Weakest area: <b>{weakest.name}</b> — {weakest.summary}
          </div>
        </div>

        <div className="lg:col-span-2 card p-6">
          <SectionTitle title="Dimensions" sub="Click a bar's drivers to understand the score" />
          <div className="space-y-4">
            {READINESS.map((d) => (
              <div key={d.id}>
                <div className="flex items-center justify-between mb-1.5">
                  <span className="font-semibold text-ink">{d.name}</span>
                  <span className={`font-bold ${d.score >= 80 ? "text-good" : d.score >= 60 ? "text-warn" : "text-risk"}`}>{d.score}</span>
                </div>
                <Progress value={d.score} tone={d.score >= 80 ? "good" : d.score >= 60 ? "warn" : "risk"} />
                <div className="mt-2 flex flex-wrap gap-1.5">
                  {d.drivers.map((dr) => (
                    <span key={dr} className="pill bg-canvas text-ink-soft">{dr}</span>
                  ))}
                </div>
              </div>
            ))}
          </div>
        </div>
      </div>

      <div className="grid sm:grid-cols-2 lg:grid-cols-4 gap-3">
        <Insight icon="TrendingUp" tone="good" title="On track" text="Compliance is strong — ITR filed and GST current." />
        <Insight icon="AlertTriangle" tone="warn" title="Act soon" text="Will is 5 years stale and omits your company stake." />
        <Insight icon="ShieldAlert" tone="risk" title="Continuity gap" text="Only one household has confirmed emergency access." />
        <Insight icon="Sparkles" tone="info" title="Opportunity" text="₹18.5L FD maturing — a chance to rebalance to target." />
      </div>
    </div>
  );
}

function Insight({ icon, tone, title, text }: { icon: string; tone: "good" | "warn" | "risk" | "info"; title: string; text: string }) {
  const map = {
    good: "bg-good/10 text-good",
    warn: "bg-warn/10 text-warn",
    risk: "bg-risk/10 text-risk",
    info: "bg-kya-soft text-kya-ink",
  }[tone];
  return (
    <div className="card p-4">
      <div className={`h-9 w-9 rounded-lg grid place-items-center ${map}`}><Icon name={icon} className="h-4 w-4" /></div>
      <div className="font-semibold text-ink mt-2.5">{title}</div>
      <p className="text-xs text-ink-muted mt-1">{text}</p>
    </div>
  );
}
