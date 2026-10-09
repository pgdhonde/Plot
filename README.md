# Tijori — Family Vault (mobile app prototype)

An interactive, mobile-first prototype that helps a family organise its assets, documents and
people in one place. Implemented from the Figma Make file
"Interactive Mobile App Prototype". All data is static mock data — there is no backend.

## Screens and flows

- **Home / Categories** — 26 categories in 5 collapsible groups, search, recently opened
- **Collection** — records per category with filters, a compact/full toggle and an add button
- **Record detail** — summary, review banner, section chips and info cards
- **Family** — family switcher sheet, relationship mind-map and generation tree
- **Documents** — upload card and document list
- **More** — support journeys and settings
- **Sheets** — add a record (stepped form with validation), move a record to another family with preview and undo toast

## Stack

React 19 + TypeScript + Vite, plain CSS (DM Sans / Playfair Display). No runtime dependencies beyond React.

```bash
npm install
npm run dev      # dev server
npm run build    # type-check + production build
npm run lint
```
