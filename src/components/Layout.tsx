import { NavLink, Outlet, useLocation } from "react-router-dom";
import { useState } from "react";
import { Icon } from "./ui";
import { FAMILY, LAYERS } from "../data/mock";

const NAV: { to: string; label: string; icon: string; layer?: string }[] = [
  { to: "/", label: "Command Centre", icon: "LayoutDashboard" },
  { to: "/kya-hai", label: "Kya Hai — What", icon: "Boxes", layer: "kya" },
  { to: "/karna-hai", label: "Karna Hai — Do", icon: "Sparkles", layer: "karna" },
  { to: "/kaun-karega", label: "Kaun Karega — Who", icon: "Users", layer: "kaun" },
  { to: "/kab", label: "Kab — When", icon: "CalendarClock", layer: "kab" },
];

const NAV2: { to: string; label: string; icon: string }[] = [
  { to: "/universe", label: "Family Universe", icon: "Orbit" },
  { to: "/journeys", label: "Life Journeys", icon: "Route" },
  { to: "/readiness", label: "Readiness & Insights", icon: "Gauge" },
  { to: "/build", label: "Build Family World", icon: "PlusCircle" },
];

export default function Layout() {
  const [open, setOpen] = useState(false);
  const loc = useLocation();

  const navItem = (n: { to: string; label: string; icon: string; layer?: string }) => (
    <NavLink
      key={n.to}
      to={n.to}
      end={n.to === "/"}
      onClick={() => setOpen(false)}
      className={({ isActive }) =>
        `flex items-center gap-3 rounded-xl px-3 py-2.5 text-sm font-medium transition-colors ${
          isActive ? "bg-ink text-white shadow-soft" : "text-ink-soft hover:bg-black/5"
        }`
      }
    >
      <Icon name={n.icon} className="h-[18px] w-[18px]" />
      <span>{n.label}</span>
      {n.layer && (
        <span
          className={`ml-auto h-2 w-2 rounded-full ${
            n.layer === "kya" ? "bg-kya" : n.layer === "karna" ? "bg-karna" : n.layer === "kaun" ? "bg-kaun" : "bg-kab"
          }`}
        />
      )}
    </NavLink>
  );

  return (
    <div className="min-h-screen flex">
      {/* Sidebar */}
      <aside
        className={`fixed z-30 inset-y-0 left-0 w-72 bg-white border-r border-black/[.06] p-4 flex flex-col transition-transform lg:translate-x-0 ${
          open ? "translate-x-0" : "-translate-x-full"
        }`}
      >
        <div className="flex items-center gap-3 px-2 py-2 mb-4">
          <div className="h-10 w-10 rounded-xl bg-brand text-white grid place-items-center font-black text-lg">त</div>
          <div>
            <div className="font-extrabold text-ink leading-none">Tijori<span className="text-brand">.ai</span></div>
            <div className="text-[11px] text-ink-muted mt-0.5">Family Operating System</div>
          </div>
        </div>

        <div className="rounded-xl bg-canvas p-3 mb-4">
          <div className="text-xs text-ink-muted">Signed in as</div>
          <div className="font-semibold text-ink text-sm">{FAMILY.name}</div>
          <div className="text-[11px] text-ink-muted mt-0.5">{FAMILY.tagline}</div>
        </div>

        <nav className="space-y-1">{NAV.map(navItem)}</nav>
        <div className="my-3 border-t border-black/[.06]" />
        <nav className="space-y-1">{NAV2.map(navItem)}</nav>

        <div className="mt-auto pt-4">
          <div className="rounded-xl border border-black/[.06] p-3 text-xs text-ink-muted">
            <div className="flex items-center gap-2 font-semibold text-ink mb-1">
              <Icon name="ShieldCheck" className="h-4 w-4 text-good" /> Zero-knowledge vault
            </div>
            No raw passwords, OTPs or keys are ever stored.
          </div>
        </div>
      </aside>

      {open && <div className="fixed inset-0 z-20 bg-black/30 lg:hidden" onClick={() => setOpen(false)} />}

      {/* Main */}
      <div className="flex-1 lg:ml-72 flex flex-col min-w-0">
        <header className="sticky top-0 z-10 bg-canvas/80 backdrop-blur border-b border-black/[.06]">
          <div className="flex items-center gap-3 px-4 lg:px-8 py-3">
            <button className="lg:hidden btn-ghost -ml-2" onClick={() => setOpen(true)}>
              <Icon name="Menu" className="h-5 w-5" />
            </button>
            <div className="hidden md:flex items-center gap-2 flex-1">
              {LAYERS.map((l) => (
                <div key={l.id} className={`pill ${l.bg} ${l.accent}`}>
                  <span className={`h-2 w-2 rounded-full ${l.dot}`} />
                  {l.name}
                  <span className="text-ink-muted font-normal hidden xl:inline">· {l.q}</span>
                </div>
              ))}
            </div>
            <div className="flex items-center gap-2 ml-auto">
              <button className="btn-ghost"><Icon name="Search" className="h-5 w-5" /></button>
              <button className="btn-ghost relative">
                <Icon name="Bell" className="h-5 w-5" />
                <span className="absolute top-1.5 right-1.5 h-2 w-2 rounded-full bg-risk" />
              </button>
              <div className="h-9 w-9 rounded-full bg-amber-500 text-white grid place-items-center font-semibold">RM</div>
            </div>
          </div>
        </header>

        <main key={loc.pathname} className="px-4 lg:px-8 py-6 animate-[fadeIn_.25s_ease] max-w-[1400px] w-full mx-auto">
          <Outlet />
        </main>
      </div>
    </div>
  );
}
