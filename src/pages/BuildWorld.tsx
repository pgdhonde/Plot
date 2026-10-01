import { useState } from "react";
import { CATEGORIES, DOMAINS } from "../data/mock";
import { Icon, SectionTitle } from "../components/ui";

const STEPS = [
  { id: 1, name: "Choose a category", icon: "FolderPlus", layer: "kya" },
  { id: 2, name: "Add the details", icon: "FileEdit", layer: "kya" },
  { id: 3, name: "Connect relationships", icon: "Link", layer: "kaun" },
  { id: 4, name: "Set when it matters", icon: "CalendarClock", layer: "kab" },
];

const RELATION_TYPES = ["OWNS", "INSURED_BY", "FINANCED_BY", "ADVISED_BY", "NOMINEE_OF", "DEPENDS_ON", "HELD_AT"];

export default function BuildWorld() {
  const [step, setStep] = useState(1);
  const [domain, setDomain] = useState<string | null>("money");
  const [category, setCategory] = useState<string | null>("bank-accounts");

  const cats = domain ? CATEGORIES.filter((c) => c.domain === domain) : [];
  const cat = CATEGORIES.find((c) => c.id === category);

  return (
    <div className="space-y-6">
      <SectionTitle
        title="Build Family World"
        sub="A guided 4-step flow to add anything the family owns — and connect it into the graph. Progressive, never overwhelming."
      />

      {/* Stepper */}
      <div className="card p-4">
        <div className="flex items-center">
          {STEPS.map((s, i) => (
            <div key={s.id} className="flex items-center flex-1 last:flex-none">
              <button onClick={() => setStep(s.id)} className="flex items-center gap-2.5">
                <span className={`h-9 w-9 rounded-full grid place-items-center font-bold text-sm ${step >= s.id ? "bg-ink text-white" : "bg-canvas text-ink-muted"}`}>
                  {step > s.id ? <Icon name="Check" className="h-4 w-4" /> : s.id}
                </span>
                <span className={`text-sm font-medium hidden md:block ${step >= s.id ? "text-ink" : "text-ink-muted"}`}>{s.name}</span>
              </button>
              {i < STEPS.length - 1 && <div className={`flex-1 h-px mx-3 ${step > s.id ? "bg-ink" : "bg-black/[.08]"}`} />}
            </div>
          ))}
        </div>
      </div>

      <div className="card p-6 min-h-[360px]">
        {step === 1 && (
          <div>
            <StepHead layer="kya" title="What are you adding?" text="Pick the domain, then the category. All 82 categories are available." />
            <div className="flex flex-wrap gap-2 mb-4">
              {DOMAINS.map((d) => (
                <button key={d.id} onClick={() => { setDomain(d.id); setCategory(null); }} className={`pill border ${domain === d.id ? "bg-ink text-white border-ink" : "bg-white text-ink-soft border-black/[.08] hover:bg-black/5"}`}>
                  <Icon name={d.icon} className="h-3.5 w-3.5" /> {d.name}
                </button>
              ))}
            </div>
            <div className="grid sm:grid-cols-2 lg:grid-cols-3 gap-3">
              {cats.map((c) => (
                <button key={c.id} onClick={() => setCategory(c.id)} className={`card p-3 text-left transition-shadow hover:shadow-lift ${category === c.id ? "ring-2 ring-ink" : ""}`}>
                  <div className="font-semibold text-ink text-sm">{c.name}</div>
                  <div className="text-xs text-ink-muted mt-0.5 line-clamp-2">{c.purpose}</div>
                </button>
              ))}
            </div>
          </div>
        )}

        {step === 2 && cat && (
          <div>
            <StepHead layer="kya" title={`Details for a ${cat.name} record`} text="Only the essentials. Documents are encrypted; sensitive secrets are never stored as raw text." />
            <div className="grid sm:grid-cols-2 gap-4 max-w-2xl">
              <Input label="Record name" placeholder={`e.g. ${cat.name} #1`} />
              {cat.keyFields.map((f) => (
                <Input key={f} label={f} placeholder={`Enter ${f.toLowerCase()}`} />
              ))}
            </div>
            <div className="mt-4 rounded-xl border-2 border-dashed border-black/[.1] p-6 text-center max-w-2xl">
              <Icon name="UploadCloud" className="h-6 w-6 text-ink-muted mx-auto" />
              <div className="text-sm text-ink mt-2 font-medium">Attach documents</div>
              <div className="text-xs text-ink-muted">{cat.typicalDocs.join(" · ")}</div>
            </div>
          </div>
        )}

        {step === 3 && (
          <div>
            <StepHead layer="kaun" title="Connect it to the graph" text="Relationships turn a flat list into a family universe — and don't grant access by themselves." />
            <div className="space-y-3 max-w-2xl">
              {[0, 1].map((i) => (
                <div key={i} className="flex items-center gap-2 rounded-xl border border-black/[.06] p-3">
                  <select className="rounded-lg border border-black/[.08] px-3 py-2 text-sm bg-white">
                    {RELATION_TYPES.map((t) => <option key={t}>{t.replace(/_/g, " ")}</option>)}
                  </select>
                  <Icon name="ArrowRight" className="h-4 w-4 text-ink-muted" />
                  <select className="flex-1 rounded-lg border border-black/[.08] px-3 py-2 text-sm bg-white">
                    <option>Rajesh Mehta</option>
                    <option>Sunita Mehta</option>
                    <option>HDFC Bank</option>
                    <option>Vikram Shah (Lawyer)</option>
                  </select>
                  <button className="btn-ghost"><Icon name="Trash2" className="h-4 w-4" /></button>
                </div>
              ))}
              <button className="btn-ghost text-ink -ml-2"><Icon name="Plus" className="h-4 w-4" /> Add another relationship</button>
            </div>
          </div>
        )}

        {step === 4 && (
          <div>
            <StepHead layer="kab" title="When should this matter?" text="Add dates and conditions so the right reminder surfaces at the right time." />
            <div className="grid sm:grid-cols-2 gap-4 max-w-2xl">
              <Input label="Key date (renewal / maturity / due)" placeholder="dd / mm / yyyy" />
              <Input label="Remind me" placeholder="30 days before" />
              <div className="sm:col-span-2">
                <label className="text-xs font-semibold text-ink-muted uppercase tracking-wide">Condition trigger (optional)</label>
                <textarea className="mt-1 w-full rounded-lg border border-black/[.08] px-3 py-2 text-sm bg-white" rows={3} placeholder="e.g. Alert if title/mutation stays pending beyond 60 days" />
              </div>
            </div>
            <div className="mt-5 flex items-center gap-2 rounded-xl bg-good/5 border border-good/20 p-3 text-sm text-good max-w-2xl">
              <Icon name="CheckCircle2" className="h-4 w-4 shrink-0" /> Ready to add — this record will appear in Kya Hai, surface actions in Karna Hai, and show on the Kab timeline.
            </div>
          </div>
        )}
      </div>

      <div className="flex items-center justify-between">
        <button className="btn-ghost border border-black/[.08]" disabled={step === 1} onClick={() => setStep((s) => Math.max(1, s - 1))}>
          <Icon name="ArrowLeft" className="h-4 w-4" /> Back
        </button>
        {step < 4 ? (
          <button className="btn-primary" onClick={() => setStep((s) => Math.min(4, s + 1))}>Continue <Icon name="ArrowRight" className="h-4 w-4" /></button>
        ) : (
          <button className="btn-primary bg-good hover:bg-good/90"><Icon name="Check" className="h-4 w-4" /> Add to Family World</button>
        )}
      </div>
    </div>
  );
}

function StepHead({ layer, title, text }: { layer: "kya" | "kaun" | "kab"; title: string; text: string }) {
  const map = { kya: "bg-kya-soft text-kya-ink", kaun: "bg-kaun-soft text-kaun-ink", kab: "bg-kab-soft text-kab-ink" };
  const label = { kya: "Kya Hai", kaun: "Kaun Karega", kab: "Kab" };
  return (
    <div className="mb-5">
      <span className={`pill ${map[layer]}`}>{label[layer]}</span>
      <h3 className="text-lg font-bold text-ink mt-2">{title}</h3>
      <p className="text-sm text-ink-muted mt-0.5 max-w-2xl">{text}</p>
    </div>
  );
}

function Input({ label, placeholder }: { label: string; placeholder: string }) {
  return (
    <div>
      <label className="text-xs font-semibold text-ink-muted uppercase tracking-wide">{label}</label>
      <input className="mt-1 w-full rounded-lg border border-black/[.08] px-3 py-2 text-sm bg-white focus:outline-none focus:ring-2 focus:ring-ink/20" placeholder={placeholder} />
    </div>
  );
}
