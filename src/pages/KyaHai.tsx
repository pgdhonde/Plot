import { useState } from "react";
import { CATEGORIES, DOMAINS, domainCategoryCount, PEOPLE, RECORDS } from "../data/mock";
import type { Category, FamilyRecord } from "../data/types";
import { Icon, SectionTitle, StatusPill } from "../components/ui";

export default function KyaHai() {
  const [domain, setDomain] = useState<string | null>(null);
  const [record, setRecord] = useState<FamilyRecord | null>(null);

  const cats = domain ? CATEGORIES.filter((c) => c.domain === domain) : CATEGORIES;
  const totalCats = DOMAINS.reduce((n, d) => n + domainCategoryCount(d.id), 0);

  return (
    <div className="space-y-6">
      <SectionTitle
        title="Kya Hai — What the family has"
        sub={`The living knowledge graph · ${totalCats} categories across ${DOMAINS.length} domains · ${RECORDS.length} connected records shown`}
      />

      {/* Domain filter chips */}
      <div className="flex flex-wrap gap-2">
        <Chip active={domain === null} onClick={() => setDomain(null)} label="All domains" count={totalCats} />
        {DOMAINS.map((d) => (
          <Chip
            key={d.id}
            active={domain === d.id}
            onClick={() => setDomain(d.id)}
            label={d.name}
            count={domainCategoryCount(d.id)}
            icon={d.icon}
          />
        ))}
      </div>

      {/* Domain cards */}
      {domain === null && (
        <div className="grid sm:grid-cols-2 lg:grid-cols-4 gap-3">
          {DOMAINS.map((d) => (
            <button key={d.id} onClick={() => setDomain(d.id)} className="card p-4 text-left hover:shadow-lift transition-shadow">
              <div className={`h-10 w-10 rounded-xl grid place-items-center ${d.tint} ${d.accent}`}>
                <Icon name={d.icon} className="h-5 w-5" />
              </div>
              <div className="font-bold text-ink mt-3">{d.name}</div>
              <div className="text-xs text-ink-muted mt-0.5">{d.blurb}</div>
              <div className="text-xs text-ink-muted mt-2">{domainCategoryCount(d.id)} categories</div>
            </button>
          ))}
        </div>
      )}

      {/* Category list */}
      <div className="grid lg:grid-cols-2 gap-3">
        {cats.map((c) => (
          <CategoryCard key={c.id} cat={c} onPick={setRecord} />
        ))}
      </div>

      {record && <RecordDrawer record={record} onClose={() => setRecord(null)} />}
    </div>
  );
}

function Chip({ active, onClick, label, count, icon }: { active: boolean; onClick: () => void; label: string; count: number; icon?: string }) {
  return (
    <button
      onClick={onClick}
      className={`pill border ${active ? "bg-ink text-white border-ink" : "bg-white text-ink-soft border-black/[.08] hover:bg-black/5"}`}
    >
      {icon && <Icon name={icon} className="h-3.5 w-3.5" />}
      {label}
      <span className={`ml-1 ${active ? "text-white/70" : "text-ink-muted"}`}>{count}</span>
    </button>
  );
}

function CategoryCard({ cat, onPick }: { cat: Category; onPick: (r: FamilyRecord) => void }) {
  const [open, setOpen] = useState(false);
  const domain = DOMAINS.find((d) => d.id === cat.domain)!;
  const records = RECORDS.filter((r) => r.categoryId === cat.id);
  return (
    <div className="card p-4">
      <button className="w-full text-left" onClick={() => setOpen((o) => !o)}>
        <div className="flex items-start gap-3">
          <div className={`h-9 w-9 rounded-lg grid place-items-center ${domain.tint} ${domain.accent} shrink-0`}>
            <Icon name={domain.icon} className="h-4 w-4" />
          </div>
          <div className="flex-1 min-w-0">
            <div className="flex items-center gap-2">
              <span className="font-semibold text-ink">{cat.name}</span>
              <span className="pill bg-canvas text-ink-muted">{cat.recordCount} records</span>
            </div>
            <p className="text-xs text-ink-muted mt-0.5">{cat.purpose}</p>
          </div>
          <Icon name={open ? "ChevronUp" : "ChevronDown"} className="h-4 w-4 text-ink-muted shrink-0" />
        </div>
      </button>

      {open && (
        <div className="mt-3 pt-3 border-t border-black/[.06] space-y-3">
          <div className="grid grid-cols-2 gap-3 text-xs">
            <Field label="Typical documents" values={cat.typicalDocs} />
            <Field label="Key fields" values={cat.keyFields} />
          </div>
          <div className="text-xs text-ink-muted">Typical owner · <span className="text-ink font-medium">{cat.typicalOwner}</span></div>
          {records.length > 0 && (
            <div className="space-y-1.5">
              <div className="text-xs font-semibold text-ink-muted uppercase tracking-wide">Connected records</div>
              {records.map((r) => (
                <button key={r.id} onClick={() => onPick(r)} className="w-full flex items-center gap-2 rounded-lg border border-black/[.06] px-3 py-2 hover:bg-canvas/60 text-left">
                  <span className="font-medium text-ink text-sm flex-1 truncate">{r.title}</span>
                  {r.value && <span className="text-xs text-ink-muted">{r.value}</span>}
                  <StatusPill status={r.status} />
                </button>
              ))}
            </div>
          )}
        </div>
      )}
    </div>
  );
}

function Field({ label, values }: { label: string; values: string[] }) {
  return (
    <div>
      <div className="text-ink-muted font-semibold uppercase tracking-wide">{label}</div>
      <div className="mt-1 flex flex-wrap gap-1">
        {values.map((v) => (
          <span key={v} className="pill bg-canvas text-ink-soft">{v}</span>
        ))}
      </div>
    </div>
  );
}

function RecordDrawer({ record, onClose }: { record: FamilyRecord; onClose: () => void }) {
  const owner = PEOPLE.find((p) => p.id === record.owner);
  const cat = CATEGORIES.find((c) => c.id === record.categoryId);
  return (
    <div className="fixed inset-0 z-40 flex justify-end">
      <div className="absolute inset-0 bg-black/30" onClick={onClose} />
      <div className="relative w-full max-w-md bg-white h-full shadow-xl p-6 overflow-y-auto animate-[slideIn_.2s_ease]">
        <div className="flex items-start justify-between">
          <div>
            <div className="text-xs text-ink-muted">{cat?.name}</div>
            <h3 className="text-xl font-extrabold text-ink mt-0.5">{record.title}</h3>
            <p className="text-sm text-ink-muted">{record.subtitle}</p>
          </div>
          <button className="btn-ghost" onClick={onClose}><Icon name="X" className="h-5 w-5" /></button>
        </div>

        <div className="mt-4 flex items-center gap-2">
          <StatusPill status={record.status} />
          {record.value && <span className="pill bg-canvas text-ink">{record.value}</span>}
        </div>

        <div className="mt-5 grid grid-cols-2 gap-3 text-sm">
          <KV label="Owner" value={owner?.name ?? "—"} />
          <KV label="Last updated" value={record.updated} />
        </div>

        {record.tags.length > 0 && (
          <div className="mt-4">
            <div className="text-xs font-semibold text-ink-muted uppercase tracking-wide mb-1.5">Tags</div>
            <div className="flex flex-wrap gap-1.5">
              {record.tags.map((t) => <span key={t} className="pill bg-canvas text-ink-soft">#{t}</span>)}
            </div>
          </div>
        )}

        <div className="mt-5">
          <div className="text-xs font-semibold text-ink-muted uppercase tracking-wide mb-2">Relationships (graph)</div>
          <div className="space-y-2">
            {record.relations.map((rel, i) => (
              <div key={i} className="flex items-center gap-2 rounded-lg border border-black/[.06] px-3 py-2 text-sm">
                <span className="pill bg-kya-soft text-kya-ink">{rel.type.replace(/_/g, " ")}</span>
                <Icon name="ArrowRight" className="h-4 w-4 text-ink-muted" />
                <span className="text-ink font-medium">{rel.targetLabel}</span>
              </div>
            ))}
          </div>
        </div>

        <div className="mt-6 flex gap-2">
          <button className="btn-primary flex-1"><Icon name="Sparkles" className="h-4 w-4" /> What can we do?</button>
          <button className="btn-ghost border border-black/[.08]"><Icon name="Share2" className="h-4 w-4" /></button>
        </div>
      </div>
    </div>
  );
}

function KV({ label, value }: { label: string; value: string }) {
  return (
    <div className="rounded-lg bg-canvas p-3">
      <div className="text-xs text-ink-muted">{label}</div>
      <div className="font-semibold text-ink mt-0.5">{value}</div>
    </div>
  );
}
