import { useMemo, useState } from "react";
import { CATEGORIES, DOMAINS, RECORDS } from "../data/mock";
import { Icon, SectionTitle, StatusDot } from "../components/ui";

type Zoom = { level: "family" } | { level: "domain"; domainId: string } | { level: "category"; categoryId: string };

export default function Universe() {
  const [zoom, setZoom] = useState<Zoom>({ level: "family" });

  const crumbs = useMemo(() => {
    const base = [{ label: "Family", onClick: () => setZoom({ level: "family" }) }];
    if (zoom.level === "domain") {
      base.push({ label: DOMAINS.find((d) => d.id === zoom.domainId)!.name, onClick: () => {} });
    }
    if (zoom.level === "category") {
      const cat = CATEGORIES.find((c) => c.id === zoom.categoryId)!;
      const dom = DOMAINS.find((d) => d.id === cat.domain)!;
      base.push({ label: dom.name, onClick: () => setZoom({ level: "domain", domainId: dom.id }) });
      base.push({ label: cat.name, onClick: () => {} });
    }
    return base;
  }, [zoom]);

  return (
    <div className="space-y-6">
      <SectionTitle
        title="Family Universe"
        sub="Progressive-zoom graph · family → domain → category → record. Click any node to zoom in."
        action={
          <div className="flex items-center gap-1 text-sm">
            {crumbs.map((c, i) => (
              <span key={i} className="flex items-center gap-1">
                {i > 0 && <Icon name="ChevronRight" className="h-4 w-4 text-ink-muted" />}
                <button onClick={c.onClick} className={`${i === crumbs.length - 1 ? "font-semibold text-ink" : "text-ink-muted hover:text-ink"}`}>{c.label}</button>
              </span>
            ))}
          </div>
        }
      />

      <div className="card p-6 lg:p-10 min-h-[460px] bg-[radial-gradient(circle_at_center,_rgba(139,94,52,.06),transparent_60%)]">
        {zoom.level === "family" && <FamilyView onPick={(domainId) => setZoom({ level: "domain", domainId })} />}
        {zoom.level === "domain" && <DomainView domainId={zoom.domainId} onPick={(categoryId) => setZoom({ level: "category", categoryId })} onBack={() => setZoom({ level: "family" })} />}
        {zoom.level === "category" && <CategoryView categoryId={zoom.categoryId} />}
      </div>
    </div>
  );
}

function Orbit({ children }: { children: React.ReactNode }) {
  return <div className="relative mx-auto" style={{ width: "min(100%, 720px)", aspectRatio: "16/10" }}>{children}</div>;
}

function FamilyView({ onPick }: { onPick: (id: string) => void }) {
  const n = DOMAINS.length;
  return (
    <Orbit>
      {/* center */}
      <div className="absolute left-1/2 top-1/2 -translate-x-1/2 -translate-y-1/2 z-10">
        <div className="h-28 w-28 rounded-full bg-brand text-white grid place-items-center text-center shadow-lift">
          <div>
            <div className="font-black text-lg leading-none">Mehta</div>
            <div className="text-[11px] opacity-80 mt-1">Family</div>
          </div>
        </div>
      </div>
      {DOMAINS.map((d, i) => {
        const ang = (i / n) * Math.PI * 2 - Math.PI / 2;
        const x = 50 + Math.cos(ang) * 40;
        const y = 50 + Math.sin(ang) * 40;
        return (
          <div key={d.id} className="absolute -translate-x-1/2 -translate-y-1/2" style={{ left: `${x}%`, top: `${y}%` }}>
            <button onClick={() => onPick(d.id)} className={`group flex flex-col items-center gap-1.5`}>
              <span className={`h-16 w-16 rounded-2xl grid place-items-center shadow-soft border border-black/[.06] bg-white ${d.accent} group-hover:scale-110 transition-transform`}>
                <Icon name={d.icon} className="h-6 w-6" />
              </span>
              <span className="text-[11px] font-semibold text-ink text-center max-w-[90px] leading-tight">{d.name}</span>
            </button>
          </div>
        );
      })}
    </Orbit>
  );
}

function DomainView({ domainId, onPick, onBack }: { domainId: string; onPick: (id: string) => void; onBack: () => void }) {
  const dom = DOMAINS.find((d) => d.id === domainId)!;
  const cats = CATEGORIES.filter((c) => c.domain === domainId);
  return (
    <div>
      <button onClick={onBack} className="btn-ghost text-ink mb-4 -ml-2"><Icon name="ArrowLeft" className="h-4 w-4" /> Family</button>
      <div className="flex items-center gap-3 mb-6">
        <div className={`h-12 w-12 rounded-xl grid place-items-center ${dom.tint} ${dom.accent}`}><Icon name={dom.icon} className="h-6 w-6" /></div>
        <div>
          <h3 className="font-extrabold text-ink text-lg">{dom.name}</h3>
          <p className="text-sm text-ink-muted">{dom.blurb}</p>
        </div>
      </div>
      <div className="grid sm:grid-cols-2 lg:grid-cols-3 gap-3">
        {cats.map((c) => (
          <button key={c.id} onClick={() => onPick(c.id)} className="card p-4 text-left hover:shadow-lift transition-shadow">
            <div className="flex items-center justify-between">
              <span className="font-semibold text-ink">{c.name}</span>
              <span className="pill bg-canvas text-ink-muted">{c.recordCount}</span>
            </div>
            <p className="text-xs text-ink-muted mt-1 line-clamp-2">{c.purpose}</p>
          </button>
        ))}
      </div>
    </div>
  );
}

function CategoryView({ categoryId }: { categoryId: string }) {
  const cat = CATEGORIES.find((c) => c.id === categoryId)!;
  const dom = DOMAINS.find((d) => d.id === cat.domain)!;
  const records = RECORDS.filter((r) => r.categoryId === categoryId);
  return (
    <div>
      <div className="flex items-center gap-3 mb-6">
        <div className={`h-12 w-12 rounded-xl grid place-items-center ${dom.tint} ${dom.accent}`}><Icon name={dom.icon} className="h-6 w-6" /></div>
        <div>
          <h3 className="font-extrabold text-ink text-lg">{cat.name}</h3>
          <p className="text-sm text-ink-muted">{cat.purpose}</p>
        </div>
      </div>
      {records.length === 0 ? (
        <div className="text-sm text-ink-muted italic">No connected records surfaced in this mockup for this category.</div>
      ) : (
        <div className="space-y-3">
          {records.map((r) => (
            <div key={r.id} className="rounded-xl border border-black/[.06] p-4 bg-white">
              <div className="flex items-center gap-2">
                <StatusDot status={r.status} />
                <span className="font-semibold text-ink">{r.title}</span>
                {r.value && <span className="pill bg-canvas text-ink ml-auto">{r.value}</span>}
              </div>
              <p className="text-sm text-ink-muted mt-1">{r.subtitle}</p>
              {r.relations.length > 0 && (
                <div className="mt-3 flex flex-wrap gap-1.5">
                  {r.relations.map((rel, i) => (
                    <span key={i} className="pill bg-kya-soft text-kya-ink">{rel.type.replace(/_/g, " ")} → {rel.targetLabel}</span>
                  ))}
                </div>
              )}
            </div>
          ))}
        </div>
      )}
    </div>
  );
}
