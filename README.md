# Tijori.ai — Family Operating System (Front-End Mockup)

A clickable front-end mockup of **Tijori.ai**, a post-login *Family Operating System* that
helps multi-generational families manage their assets, obligations, relationships, and
continuity. Built from the v1.0 product & functional specification.

> This is a **UI mockup**: all data is static/mock, there is no backend, and no real
> credentials or documents are stored. It exists to demonstrate the product's structure,
> flows, and visual language.

## The four-layer concept

Every record, action, person, and trigger flows through four product layers:

| Layer | Question | Role | Accent |
|---|---|---|---|
| **Kya Hai** | What does the family have? | Knowledge & Asset Graph | 🔵 blue |
| **Karna Hai** | What can we do with it? | Possibility & Decision Engine | 🟣 violet |
| **Kaun Karega** | Who can make it happen? | Execution & Trusted Network | 🟢 teal |
| **Kab** | When should we act? | Trigger, Timeline & Continuity | 🟠 amber |

## Screens included

| Route | Screen | What it shows |
|---|---|---|
| `/` | **Command Centre** | Daily surface: readiness score, priority queue, open decisions, bills, soon-to-fire triggers |
| `/kya-hai` | **Kya Hai** | 82-category knowledge graph across 8 domains, with expandable categories and a record drawer showing typed graph relations |
| `/karna-hai` | **Karna Hai** | Possibility engine — pick an action (sell, rent, pledge, renew, claim, file, plan…) to see eligible assets, guided steps, and who can help |
| `/kaun-karega` | **Kaun Karega** | Trusted network with least-privilege access levels and an auditable access ledger |
| `/kab` | **Kab** | Timeline of date / condition / life-event / continuity triggers, plus a continuity-rehearsal callout |
| `/universe` | **Family Universe** | Progressive-zoom graph: family → domain → category → record |
| `/journeys` | **Life Journeys** | Catalogue of life journeys across 10 groups (20 of 100 shown) with step/role/category detail |
| `/readiness` | **Readiness & Insights** | Explainable continuity score across 5 dimensions with drivers and insights |
| `/build` | **Build Family World** | 4-step guided *Add & Connect* workflow (category → details → relationships → timing) |

## Design principles reflected in the UI

- **Progressive disclosure** — family overview → domain → category → record.
- **Least-privilege sharing** — relationships never grant access; grants are explicit and shown in a ledger.
- **Never store secrets** — the UI explicitly notes no raw passwords, OTPs, or keys are stored.
- **Continuity over completeness** — readiness surfaces gaps (e.g. a stale will) rather than just coverage.

## Tech stack

- **React 19 + TypeScript** via **Vite**
- **Tailwind CSS** (custom four-layer palette + "vault bronze" brand)
- **React Router** for navigation
- **lucide-react** icons (tree-shaken via an explicit registry)

## Getting started

```bash
npm install
npm run dev      # start the dev server
npm run build    # type-check + production build
npm run preview  # preview the production build
```

## Project structure

```
src/
  components/
    Layout.tsx     # app shell: sidebar nav + topbar with the four-layer legend
    ui.tsx         # shared primitives (Icon, StatusPill, ScoreRing, Progress, Avatar…)
    icons.ts       # explicit lucide icon registry
  data/
    types.ts       # domain types modeled on the spec's entities
    mock.ts        # all mock data: domains, categories, records, people, actions, triggers, journeys, readiness
  pages/           # one file per screen
  App.tsx          # routes
  main.tsx         # entry
```

All content is derived from the Tijori.ai product specification and is illustrative only.
