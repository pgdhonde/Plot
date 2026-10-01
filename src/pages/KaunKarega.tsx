import { useState } from "react";
import { PEOPLE } from "../data/mock";
import type { Person, PersonRole } from "../data/types";
import { Avatar, Icon, SectionTitle } from "../components/ui";

const ROLE_GROUPS: { id: string; label: string; roles: PersonRole[] }[] = [
  { id: "all", label: "Everyone", roles: ["owner", "spouse", "child", "parent", "advisor", "professional", "service"] },
  { id: "family", label: "Family", roles: ["owner", "spouse", "child", "parent"] },
  { id: "advisors", label: "Advisors", roles: ["advisor"] },
  { id: "pros", label: "Professionals & Services", roles: ["professional", "service"] },
];

const ACCESS_META: Record<Person["access"], { cls: string; label: string }> = {
  full: { cls: "bg-good/10 text-good", label: "Full access" },
  limited: { cls: "bg-kab-soft text-kab-ink", label: "Limited" },
  view: { cls: "bg-kya-soft text-kya-ink", label: "View only" },
  none: { cls: "bg-black/5 text-ink-muted", label: "No access" },
};

export default function KaunKarega() {
  const [group, setGroup] = useState("all");
  const sel = ROLE_GROUPS.find((g) => g.id === group)!;
  const people = PEOPLE.filter((p) => sel.roles.includes(p.role));

  return (
    <div className="space-y-6">
      <SectionTitle
        title="Kaun Karega — Who can make it happen"
        sub="Your trusted network. Relationships don't grant access — every permission is explicit and auditable (least-privilege)."
      />

      <div className="flex flex-wrap gap-2">
        {ROLE_GROUPS.map((g) => (
          <button
            key={g.id}
            onClick={() => setGroup(g.id)}
            className={`pill border ${group === g.id ? "bg-ink text-white border-ink" : "bg-white text-ink-soft border-black/[.08] hover:bg-black/5"}`}
          >
            {g.label}
          </button>
        ))}
      </div>

      <div className="grid sm:grid-cols-2 lg:grid-cols-3 gap-3">
        {people.map((p) => (
          <div key={p.id} className="card p-4">
            <div className="flex items-start gap-3">
              <Avatar name={p.name} color={p.avatarColor} size={44} />
              <div className="flex-1 min-w-0">
                <div className="font-bold text-ink truncate">{p.name}</div>
                <div className="text-xs text-ink-muted">{p.relation}</div>
              </div>
              {p.trusted && (
                <span title="Trusted" className="text-kaun"><Icon name="BadgeCheck" className="h-5 w-5" /></span>
              )}
            </div>

            <div className="mt-3 flex items-center gap-2">
              <span className={`pill ${ACCESS_META[p.access].cls}`}>
                <Icon name="Lock" className="h-3 w-3" />
                {ACCESS_META[p.access].label}
              </span>
            </div>

            {p.skills.length > 0 && (
              <div className="mt-3">
                <div className="text-[11px] font-semibold text-ink-muted uppercase tracking-wide mb-1">Can help with</div>
                <div className="flex flex-wrap gap-1">
                  {p.skills.map((s) => (
                    <span key={s} className="pill bg-karna-soft text-karna-ink">{s}</span>
                  ))}
                </div>
              </div>
            )}

            <div className="mt-3 pt-3 border-t border-black/[.06] flex items-center justify-between">
              <span className="text-xs text-ink-muted flex items-center gap-1.5">
                <Icon name="Phone" className="h-3.5 w-3.5" /> {p.phone ?? "—"}
              </span>
              <button className="btn-ghost text-ink text-xs">Manage access</button>
            </div>
          </div>
        ))}
      </div>

      <div className="card p-5">
        <SectionTitle title="Access ledger" sub="Every grant is logged — who can see or do what, and since when" />
        <div className="overflow-x-auto">
          <table className="w-full text-sm">
            <thead>
              <tr className="text-left text-ink-muted border-b border-black/[.06]">
                <th className="py-2 font-semibold">Person</th>
                <th className="py-2 font-semibold">Relation</th>
                <th className="py-2 font-semibold">Access</th>
                <th className="py-2 font-semibold">Trusted</th>
              </tr>
            </thead>
            <tbody>
              {PEOPLE.map((p) => (
                <tr key={p.id} className="border-b border-black/[.04]">
                  <td className="py-2.5">
                    <div className="flex items-center gap-2">
                      <Avatar name={p.name} color={p.avatarColor} size={26} />
                      <span className="font-medium text-ink">{p.name}</span>
                    </div>
                  </td>
                  <td className="py-2.5 text-ink-muted">{p.relation}</td>
                  <td className="py-2.5"><span className={`pill ${ACCESS_META[p.access].cls}`}>{ACCESS_META[p.access].label}</span></td>
                  <td className="py-2.5">{p.trusted ? <Icon name="Check" className="h-4 w-4 text-good" /> : <Icon name="Minus" className="h-4 w-4 text-ink-muted" />}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </div>
    </div>
  );
}
