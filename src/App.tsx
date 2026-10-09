import { useMemo, useState } from "react";

type Screen =
  | { name: "home" }
  | { name: "categories" }
  | { name: "collection"; category: string }
  | { name: "detail"; id: string }
  | { name: "family" }
  | { name: "documents" }
  | { name: "more" };

type RecordItem = {
  id: string;
  category: string;
  name: string;
  subtitle: string;
  value?: number;
  meta: string;
  secondary: string;
  documents: number;
  review?: string;
  family: string;
};

const families = ["Prashant’s Family", "Sanjay’s Family", "Ajit’s Family"];

const categoryGroups = [
  {
    title: "Wealth & Assets",
    items: [
      ["Property", "building"],
      ["Bank Accounts", "bank"],
      ["Investments", "chart"],
      ["Loans & Liabilities", "receipt"],
      ["Insurance", "shield"],
      ["Jewellery", "diamond"],
      ["Vehicles", "car"],
      ["Digital Assets", "cloud"],
    ],
  },
  {
    title: "Work & Compliance",
    items: [
      ["Business", "briefcase"],
      ["Income Tax", "calculator"],
      ["Legal", "scale"],
      ["Employment & Career", "id"],
    ],
  },
  {
    title: "Family & Wellbeing",
    items: [
      ["Medical", "medical"],
      ["Education", "book"],
      ["IDs & Certificates", "badge"],
      ["Will & Succession", "scroll"],
    ],
  },
  {
    title: "People & Support",
    items: [
      ["Friends", "users"],
      ["Relatives", "family"],
      ["Emergency Contacts", "phone"],
      ["Service Providers", "tools"],
      ["Pets", "heart"],
    ],
  },
  {
    title: "Life & Legacy",
    items: [
      ["Traditions & Rituals", "lamp"],
      ["Photos & Memories", "image"],
      ["Recipes", "recipe"],
      ["Utilities & Bills", "bolt"],
      ["Documents Vault", "folder"],
    ],
  },
];

const propertySeed = [
  ["Powai Home", "Powai, Mumbai", 38500000, "Prashant & Meera Sharma", "Heir information recorded", 8, ""],
  ["Pune Plot", "Hinjewadi, Pune", 12600000, "Prashant Sharma", "Nominee not applicable", 4, "Property tax receipt needs updating"],
  ["Ancestral House", "Nashik, Maharashtra", 21000000, "Sharma family, jointly held", "Legal heirs need confirmation", 6, "Confirm legal heir information"],
  ["Thane Apartment", "Hiranandani Estate, Thane", 17800000, "Meera Sharma", "Nominee recorded", 7, ""],
  ["Alibaug Land", "Zirad, Alibaug", 9400000, "Prashant Sharma", "Heir information missing", 3, "Add heir information"],
  ["Commercial Office", "Andheri East, Mumbai", 24200000, "PS Consulting LLP", "Authorised contact recorded", 9, ""],
  ["Nashik Plot", "Gangapur Road, Nashik", 7200000, "Prashant & Rohan Sharma", "Heir information recorded", 5, ""],
  ["Goa Holiday Home", "Assagao, Goa", 19800000, "Meera Sharma", "Nominee recorded", 6, "Insurance expires in 18 days"],
  ["Warehouse Unit", "Bhiwandi, Thane", 14800000, "PS Consulting LLP", "Authorised contact missing", 4, "Add an authorised contact"],
  ["Agricultural Land", "Satara, Maharashtra", 8600000, "Prashant Sharma", "Legal heirs need confirmation", 3, "Review ownership documents"],
];

const bankSeed = [
  ["HDFC Savings", "HDFC Bank •••• 4821", 1850000, "Prashant Sharma", "Nominee: Meera Sharma", 3, ""],
  ["SBI Joint Account", "State Bank of India •••• 7390", 920000, "Prashant & Meera", "Either or survivor", 2, ""],
  ["ICICI Salary Account", "ICICI Bank •••• 1176", 460000, "Prashant Sharma", "Nominee not recorded", 2, "Add nomination information"],
  ["Axis Current Account", "Axis Bank •••• 9204", 2240000, "PS Consulting LLP", "Authorised signatory recorded", 4, ""],
  ["Kotak Savings", "Kotak Mahindra •••• 6148", 680000, "Meera Sharma", "Nominee: Rohan Sharma", 2, ""],
  ["SBI Fixed Deposit", "State Bank of India •••• 3312", 1500000, "Prashant Sharma", "Matures 14 Nov 2025", 3, ""],
  ["HDFC Fixed Deposit", "HDFC Bank •••• 8055", 2200000, "Meera Sharma", "Nominee recorded", 3, ""],
  ["PNB Savings", "Punjab National Bank •••• 2408", 315000, "Prashant Sharma", "Nominee needs review", 1, "Confirm nominee details"],
  ["IDFC Savings", "IDFC FIRST Bank •••• 7811", 540000, "Rohan Sharma", "Nominee: Meera Sharma", 2, ""],
  ["Post Office Account", "India Post •••• 5067", 780000, "Meera Sharma", "Nominee recorded", 2, "Update passbook scan"],
];

const insuranceSeed = [
  ["Term Life Cover", "HDFC Life • Policy ••9082", 25000000, "Prashant Sharma", "Renews 18 Sep 2025", 5, ""],
  ["Family Health Plan", "Niva Bupa • Policy ••4421", 2000000, "Family floater", "Renews 04 Jul 2025", 7, "Renewal due in 24 days"],
  ["Powai Home Insurance", "ICICI Lombard • Policy ••3108", 12000000, "Powai Home", "Renews 11 Jan 2026", 4, ""],
  ["Car Insurance", "Tata AIG • Policy ••1730", 1800000, "Honda City", "Renews 28 Aug 2025", 3, ""],
  ["Personal Accident", "Bajaj Allianz • Policy ••6019", 5000000, "Prashant Sharma", "Renews 19 Dec 2025", 3, ""],
  ["Meera Term Plan", "LIC • Policy ••7620", 10000000, "Meera Sharma", "Premium due 02 Oct 2025", 4, ""],
  ["Office Insurance", "New India • Policy ••0244", 8000000, "Commercial Office", "Renews 16 Mar 2026", 5, ""],
  ["Travel Insurance", "Care • Policy ••8152", 1000000, "Prashant & Meera", "Ends 30 Jun 2025", 2, "Policy ending soon"],
  ["Goa Home Insurance", "HDFC ERGO • Policy ••2854", 9000000, "Goa Holiday Home", "Renews 29 Jun 2025", 4, "Renewal due in 18 days"],
  ["Jewellery Cover", "Digit • Policy ••5901", 2500000, "Meera Sharma", "Renews 08 Feb 2026", 3, ""],
];

const investmentSeed = [
  ["Equity Mutual Funds", "4 folios • CAMS", 8600000, "Prashant Sharma", "Nominee recorded", 8, ""],
  ["PPF Account", "SBI • PPF ••2014", 3400000, "Prashant Sharma", "Matures Mar 2029", 4, ""],
  ["NPS Tier I", "PRAN •••• 6028", 2800000, "Prashant Sharma", "Nominee recorded", 3, ""],
  ["Direct Equity", "Zerodha • BO ••4419", 6200000, "Prashant Sharma", "Nominee needs review", 6, "Review nomination"],
  ["Meera Mutual Funds", "3 folios • KFintech", 4100000, "Meera Sharma", "Nominee recorded", 5, ""],
  ["Sovereign Gold Bonds", "RBI SGB 2021-22", 950000, "Meera Sharma", "Matures 2029", 2, ""],
  ["EPF", "UAN •••• 7832", 3800000, "Prashant Sharma", "e-Nomination recorded", 3, ""],
  ["Company Shares", "PS Consulting LLP", 7500000, "Prashant Sharma", "Succession note missing", 4, "Add succession note"],
  ["Senior Citizen Scheme", "India Post ••6420", 1800000, "Savita Sharma", "Nominee recorded", 3, ""],
  ["Tax-free Bonds", "NHAI 2016", 1200000, "Prashant Sharma", "Nominee: Meera", 2, ""],
];

const medicalSeed = [
  ["Prashant — Health Profile", "Blood group B+ • Updated 2 May", undefined, "Prashant Sharma", "Dr A. Menon linked", 6, ""],
  ["Meera — Health Profile", "Blood group O+ • Updated 18 Apr", undefined, "Meera Sharma", "Dr N. Shah linked", 5, ""],
  ["Savita — Health Profile", "Blood group A+ • Updated 22 May", undefined, "Savita Sharma", "Caregiver: Meera", 8, "Review medication list"],
  ["Rohan — Health Profile", "Blood group AB+ • Updated 10 Jan", undefined, "Rohan Sharma", "Emergency contact linked", 3, ""],
  ["Family Vaccination Records", "12 entries • 4 members", undefined, "Sharma family", "Last updated Mar 2025", 12, ""],
  ["Savita — Prescriptions", "5 active prescriptions", undefined, "Savita Sharma", "Apollo Pharmacy linked", 7, ""],
  ["Prashant — Annual Reports", "3 annual health checks", undefined, "Prashant Sharma", "Next check due Aug", 9, ""],
  ["Meera — Allergies", "Penicillin allergy noted", undefined, "Meera Sharma", "Emergency note visible", 2, ""],
  ["Family Doctors", "4 trusted professionals", undefined, "Sharma family", "Contacts verified May 2025", 1, ""],
  ["Emergency Medical Notes", "Instructions for 3 members", undefined, "Sharma family", "Offline copy available", 4, "Add note for Rohan"],
];

const documentSeed = [
  ["Powai Sale Deed", "PDF • 12 pages • 8.4 MB", undefined, "Linked to Powai Home", "Added 14 May 2025", 1, ""],
  ["Property Registration", "PDF • 6 pages • 3.1 MB", undefined, "Linked to Powai Home", "Added 14 May 2025", 1, ""],
  ["HDFC Policy Schedule", "PDF • 9 pages • 2.8 MB", undefined, "Linked to Term Life Cover", "Added 02 May 2025", 2, ""],
  ["Family Health Cards", "PDF • 4 pages • 1.2 MB", undefined, "Linked to Family Health Plan", "Added 18 Apr 2025", 1, ""],
  ["Prashant PAN Card", "Image • 1 page • 640 KB", undefined, "Linked to Prashant Sharma", "Updated 09 Mar 2025", 3, ""],
  ["Pune Plot 7/12 Extract", "PDF • 3 pages • 980 KB", undefined, "Linked to Pune Plot", "Added 22 Feb 2025", 1, "Newer copy may be available"],
  ["NPS Statement FY24", "PDF • 7 pages • 1.6 MB", undefined, "Linked to NPS Tier I", "Added 08 Feb 2025", 1, ""],
  ["Will — Draft Copy", "PDF • 14 pages • 4.2 MB", undefined, "Linked to Will & Succession", "Added 12 Jan 2025", 4, "Marked as draft — review status"],
  ["Savita Prescription", "Image • 2 pages • 1.1 MB", undefined, "Linked to Savita — Prescriptions", "Added 28 May 2025", 2, ""],
  ["Office Lease Agreement", "PDF • 18 pages • 9.8 MB", undefined, "Linked to Commercial Office", "Added 05 Dec 2024", 2, ""],
];

function makeRecords(category: string, seed: (string | number | undefined)[][]): RecordItem[] {
  return seed.map((r, index) => ({
    id: `${category.toLowerCase().replace(/\W/g, "-")}-${index}`,
    category,
    name: r[0] as string,
    subtitle: r[1] as string,
    value: r[2] as number | undefined,
    meta: r[3] as string,
    secondary: r[4] as string,
    documents: r[5] as number,
    review: (r[6] as string) || undefined,
    family: "Prashant’s Family",
  }));
}

const initialRecords = [
  ...makeRecords("Property", propertySeed),
  ...makeRecords("Bank Accounts", bankSeed),
  ...makeRecords("Insurance", insuranceSeed),
  ...makeRecords("Investments", investmentSeed),
  ...makeRecords("Medical", medicalSeed),
  ...makeRecords("Documents Vault", documentSeed),
];

const iconPaths: Record<string, React.ReactNode> = {
  home: <><path d="M3 11.5 12 4l9 7.5"/><path d="M5.5 10v10h13V10M9 20v-6h6v6"/></>,
  grid: <><rect x="4" y="4" width="6" height="6" rx="1"/><rect x="14" y="4" width="6" height="6" rx="1"/><rect x="4" y="14" width="6" height="6" rx="1"/><rect x="14" y="14" width="6" height="6" rx="1"/></>,
  users: <><circle cx="9" cy="8" r="3"/><path d="M3.5 20v-2.5A4.5 4.5 0 0 1 8 13h2a4.5 4.5 0 0 1 4.5 4.5V20M16 4.5a3 3 0 0 1 0 6M16.5 13a4 4 0 0 1 4 4v2"/></>,
  family: <><circle cx="8" cy="8" r="3"/><circle cx="17" cy="9" r="2.5"/><path d="M2.5 20v-3a4 4 0 0 1 4-4h3a4 4 0 0 1 4 4v3M14 14h2.5a4 4 0 0 1 4 4v2"/></>,
  folder: <><path d="M3 6.5h7l2 2h9v10.5a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2Z"/><path d="M3 9h18"/></>,
  more: <><circle cx="5" cy="12" r="1"/><circle cx="12" cy="12" r="1"/><circle cx="19" cy="12" r="1"/></>,
  building: <><path d="M4 21V8l8-4 8 4v13"/><path d="M9 21v-4h6v4M8 10h2m4 0h2M8 14h2m4 0h2M2 21h20"/></>,
  bank: <><path d="m3 9 9-5 9 5M5 10h14M6 10v8m4-8v8m4-8v8m4-8v8M3 21h18M4 18h16"/></>,
  chart: <><path d="M4 20V10m6 10V4m6 16v-7m5 7H2"/></>,
  receipt: <><path d="M6 3h12v18l-3-2-3 2-3-2-3 2Z"/><path d="M9 8h6M9 12h6M9 16h3"/></>,
  shield: <><path d="M12 3 4.5 6v5.5c0 4.8 3.2 7.8 7.5 9.5 4.3-1.7 7.5-4.7 7.5-9.5V6Z"/><path d="m9 12 2 2 4-5"/></>,
  diamond: <><path d="m3 9 4-5h10l4 5-9 12Z"/><path d="m3 9 9 3 9-3M7 4l5 8 5-8"/></>,
  car: <><path d="m5 11 2-5h10l2 5M3 12h18v6H3zM6 18v2m12-2v2M7 15h.01M17 15h.01"/></>,
  cloud: <><path d="M7 18a4 4 0 1 1 .8-7.9A5.5 5.5 0 0 1 18.5 12 3 3 0 0 1 18 18Z"/><path d="M12 10v6m-2-2 2 2 2-2"/></>,
  briefcase: <><rect x="3" y="7" width="18" height="13" rx="2"/><path d="M9 7V4h6v3M3 12h18M10 12v2h4v-2"/></>,
  calculator: <><rect x="5" y="3" width="14" height="18" rx="2"/><path d="M8 7h8M8 11h.01M12 11h.01M16 11h.01M8 15h.01M12 15h.01M16 15h.01"/></>,
  scale: <><path d="M12 4v16M7 21h10M5 7h14M5 7l-3 6h6Zm14 0-3 6h6Z"/></>,
  id: <><rect x="3" y="5" width="18" height="14" rx="2"/><circle cx="9" cy="11" r="2"/><path d="M6 16c.7-1.5 1.7-2 3-2s2.3.5 3 2M14 10h4M14 14h4"/></>,
  medical: <><path d="M12 21s-8-4.7-8-11a4.5 4.5 0 0 1 8-2.8A4.5 4.5 0 0 1 20 10c0 6.3-8 11-8 11Z"/><path d="M9 12h6M12 9v6"/></>,
  book: <><path d="M4 5a3 3 0 0 1 3-2h5v17H7a3 3 0 0 0-3 2ZM20 5a3 3 0 0 0-3-2h-5v17h5a3 3 0 0 1 3 2Z"/></>,
  badge: <><path d="M12 3 5 6v5c0 4 2.6 7.2 7 9 4.4-1.8 7-5 7-9V6Z"/><path d="m9 11 2 2 4-4"/></>,
  scroll: <><path d="M7 4h12v15a2 2 0 0 1-2 2H7a3 3 0 0 1-3-3V6a2 2 0 0 1 2-2h1v14a3 3 0 0 1-3 0M10 8h6m-6 4h6"/></>,
  phone: <><path d="M6.5 3h3l1.5 5-2 1.5a15 15 0 0 0 5.5 5.5l1.5-2 5 1.5v3c0 1.4-1.1 2.5-2.5 2.5C10.5 20 4 13.5 4 5.5 4 4.1 5.1 3 6.5 3Z"/></>,
  tools: <><path d="m14 6 4-3 3 3-3 4M13 7l4 4-9 9H4v-4Z"/><path d="m6 14 4 4"/></>,
  heart: <><path d="M12 21s-8-4.7-8-11a4.5 4.5 0 0 1 8-2.8A4.5 4.5 0 0 1 20 10c0 6.3-8 11-8 11Z"/></>,
  lamp: <><path d="M9 21h6M12 17v4M7 17h10l-2-5H9ZM12 12V4m-3 3 3-3 3 3"/></>,
  image: <><rect x="3" y="4" width="18" height="16" rx="2"/><circle cx="9" cy="9" r="2"/><path d="m3 17 5-5 4 4 3-3 6 6"/></>,
  recipe: <><path d="M7 3h10v18H7a3 3 0 0 1-3-3V6a3 3 0 0 1 3-3Z"/><path d="M7 3v18M11 8h3m-3 4h3"/></>,
  bolt: <><path d="m13 2-8 12h7l-1 8 8-12h-7Z"/></>,
  search: <><circle cx="11" cy="11" r="7"/><path d="m20 20-4-4"/></>,
  chevron: <path d="m9 18 6-6-6-6"/>,
  down: <path d="m6 9 6 6 6-6"/>,
  back: <path d="m15 18-6-6 6-6"/>,
  scan: <><path d="M4 8V4h4m8 0h4v4m0 8v4h-4M8 20H4v-4"/><path d="M7 12h10"/></>,
  plus: <><path d="M12 5v14M5 12h14"/></>,
  fileSearch: <><path d="M14 3H6v18h12V7Z"/><path d="M14 3v4h4M8 12h6m-6 4h4"/></>,
  support: <><path d="M4 13a8 8 0 0 1 16 0v4h-3v-5h3M4 12h3v5H4z"/><path d="M17 19c-1 2-3 2-5 2"/></>,
  bell: <><path d="M18 9a6 6 0 0 0-12 0c0 7-3 7-3 9h18c0-2-3-2-3-9M10 21h4"/></>,
  filter: <><path d="M4 6h16M7 12h10M10 18h4"/></>,
  sort: <><path d="M8 6h12M8 12h8M8 18h4M4 4v16m-2-3 2 3 2-3"/></>,
  list: <><path d="M9 6h11M9 12h11M9 18h11"/><circle cx="4" cy="6" r="1"/><circle cx="4" cy="12" r="1"/><circle cx="4" cy="18" r="1"/></>,
  check: <path d="m5 12 4 4L19 6"/>,
  alert: <><circle cx="12" cy="12" r="9"/><path d="M12 7v6m0 4h.01"/></>,
  clock: <><circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/></>,
  rupee: <><path d="M7 5h10M7 9h10M7 5c5 0 5 7 0 7l8 7"/></>,
  eye: <><path d="M2.5 12s3.5-6 9.5-6 9.5 6 9.5 6-3.5 6-9.5 6-9.5-6-9.5-6Z"/><circle cx="12" cy="12" r="2.5"/></>,
  dots: <><circle cx="5" cy="12" r="1"/><circle cx="12" cy="12" r="1"/><circle cx="19" cy="12" r="1"/></>,
  map: <><path d="m3 6 6-3 6 3 6-3v15l-6 3-6-3-6 3ZM9 3v15m6-12v15"/></>,
  upload: <><path d="M12 16V4m-4 4 4-4 4 4M5 14v6h14v-6"/></>,
};

function Icon({ name, size = 22 }: { name: string; size?: number }) {
  return <svg className="icon" width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">{iconPaths[name] || iconPaths.folder}</svg>;
}

function formatValue(value?: number) {
  if (value === undefined) return "";
  if (value >= 10000000) return `₹${(value / 10000000).toFixed(value % 10000000 ? 1 : 0)} cr`;
  if (value >= 100000) return `₹${(value / 100000).toFixed(value % 100000 ? 1 : 0)} lakh`;
  return `₹${value.toLocaleString("en-IN")}`;
}

function AppButton({ children, className = "", onClick, ariaLabel, disabled }: { children?: React.ReactNode; className?: string; onClick?: () => void; ariaLabel?: string; disabled?: boolean }) {
  return <button className={className} onClick={onClick} aria-label={ariaLabel} disabled={disabled}>{children}</button>;
}

function Header({ family, onFamily, onBack, title }: { family: string; onFamily: () => void; onBack?: () => void; title?: string }) {
  return (
    <header className="app-header">
      <div className="brand-row">
        {onBack ? <AppButton className="icon-button" onClick={onBack} ariaLabel="Go back"><Icon name="back" /></AppButton> : <div className="brand-mark">T</div>}
        <div className="header-copy">
          <span className="eyebrow">{title ? "TIJORI.AI" : "YOUR FAMILY SPACE"}</span>
          <strong>{title || "Namaste, Prashant"}</strong>
        </div>
        <AppButton className="icon-button notification" ariaLabel="Notifications"><Icon name="bell" /><i /></AppButton>
      </div>
      <AppButton className="family-pill" onClick={onFamily}>
        <span className="family-avatar">{family.charAt(0)}</span>
        <span><small>Organising for</small><b>{family}</b></span>
        <Icon name="down" size={18} />
      </AppButton>
    </header>
  );
}

function BottomNav({ current, go }: { current: string; go: (s: Screen) => void }) {
  const items: [string, string, Screen][] = [
    ["Home", "home", { name: "home" }],
    ["Categories", "grid", { name: "categories" }],
    ["Family", "family", { name: "family" }],
    ["Documents", "folder", { name: "documents" }],
    ["More", "more", { name: "more" }],
  ];
  return <nav className="bottom-nav">{items.map(([label, icon, screen]) => <AppButton key={label} className={current === screen.name ? "nav-item active" : "nav-item"} onClick={() => go(screen)}><span><Icon name={icon} size={23} /></span><small>{label}</small></AppButton>)}</nav>;
}

function CategoryArt({ icon, large = false }: { icon: string; large?: boolean }) {
  return <div className={large ? "category-art large" : "category-art"}><span className="art-orbit" /><Icon name={icon} size={large ? 42 : 25} /></div>;
}

function Categories({ family, records, go }: { family: string; records: RecordItem[]; go: (s: Screen) => void }) {
  const [query, setQuery] = useState("");
  const [openGroups, setOpenGroups] = useState<string[]>(["Wealth & Assets", "Family & Wellbeing"]);
  const filteredGroups = categoryGroups.map(g => ({ ...g, items: g.items.filter(i => i[0].toLowerCase().includes(query.toLowerCase())) })).filter(g => g.items.length);
  const recordCount = (name: string) => {
    const exact = records.filter(r => r.family === family && r.category === name).length;
    if (exact) return exact;
    const base = categoryGroups.flatMap(g => g.items).findIndex(i => i[0] === name) % 5 + 1;
    return family === families[0] ? base : family === families[1] ? Math.max(0, base - 2) : Math.max(0, base - 3);
  };
  return <main className="content categories-page">
    <section className="intro-card">
      <div>
        <span className="eyebrow gold">26 AREAS, ONE CLEAR VIEW</span>
        <h1>Everything your family may need, thoughtfully organised.</h1>
        <p>Start with what matters today. You can build this over time.</p>
      </div>
      <div className="vault-illustration"><div className="vault-door"><span /><b>T</b></div></div>
    </section>
    <label className="search-box"><Icon name="search" /><input value={query} onChange={e => setQuery(e.target.value)} placeholder="Search categories or records" /><kbd>⌕</kbd></label>
    {!query && <>
      <div className="section-heading"><div><span className="eyebrow">PICK UP QUICKLY</span><h2>Recently opened</h2></div></div>
      <div className="recent-row">
        {[["Property", "building"], ["Documents Vault", "folder"], ["Medical", "medical"]].map(([name, icon]) => <AppButton key={name} className="recent-chip" onClick={() => go({ name: "collection", category: name })}><CategoryArt icon={icon} /><span><b>{name}</b><small>{recordCount(name)} records</small></span></AppButton>)}
      </div>
    </>}
    <div className="section-heading browse-heading"><div><span className="eyebrow">BROWSE ALL</span><h2>{query ? "Search results" : "Your categories"}</h2></div><span className="count-label">26 total</span></div>
    {filteredGroups.length === 0 ? <div className="empty-state"><CategoryArt icon="search" large /><h2>No matches found</h2><p>Try a category, asset name, or family member.</p><AppButton className="secondary-button" onClick={() => setQuery("")}>Clear search</AppButton></div> :
      filteredGroups.map(group => {
        const open = query.length > 0 || openGroups.includes(group.title);
        return <section className="category-group" key={group.title}>
          <AppButton className="group-header" onClick={() => setOpenGroups(v => v.includes(group.title) ? v.filter(x => x !== group.title) : [...v, group.title])}>
            <span><i />{group.title}</span><span>{group.items.length} categories <Icon name={open ? "down" : "chevron"} size={18} /></span>
          </AppButton>
          {open && <div className="category-grid">{group.items.map(([name, icon]) => {
            const count = recordCount(name);
            const reviews = records.filter(r => r.family === family && r.category === name && r.review).length;
            return <AppButton className="category-tile" key={name} onClick={() => go({ name: "collection", category: name })}>
              <div className="tile-top"><CategoryArt icon={icon} />{reviews > 0 && <span className="attention-dot"><Icon name="alert" size={14} /> {reviews}</span>}</div>
              <strong>{name}</strong><span>{count ? `${count} record${count > 1 ? "s" : ""}` : "Ready to start"}</span>
              <div className="tile-link">View category <Icon name="chevron" size={15} /></div>
            </AppButton>;
          })}</div>}
        </section>;
      })}
  </main>;
}

function Collection({ category, family, records, go, openMove, openAdd }: { category: string; family: string; records: RecordItem[]; go: (s: Screen) => void; openMove: (id: string) => void; openAdd: () => void }) {
  const [filter, setFilter] = useState("All");
  const [sort, setSort] = useState("Recent");
  const [query, setQuery] = useState("");
  const [compact, setCompact] = useState(false);
  const items = useMemo(() => records.filter(r => r.category === category && r.family === family && r.name.toLowerCase().includes(query.toLowerCase())).filter(r => filter === "Needs review" ? r.review : filter === "With documents" ? r.documents > 0 : true).sort((a, b) => sort === "Name" ? a.name.localeCompare(b.name) : sort === "Review first" ? Number(!!b.review) - Number(!!a.review) : 0), [records, category, family, query, filter, sort]);
  const all = records.filter(r => r.category === category && r.family === family);
  const value = all.reduce((sum, r) => sum + (r.value || 0), 0);
  const docs = all.reduce((sum, r) => sum + r.documents, 0);
  const icon = categoryGroups.flatMap(g => g.items).find(i => i[0] === category)?.[1] || "folder";
  return <main className="content collection-page">
    <section className="collection-hero">
      <div><span className="eyebrow">{category === "Property" ? "YOUR PLACES & PROPERTY" : `YOUR ${category.toUpperCase()}`}</span><h1>{category}</h1><p>{collectionDescription(category)}</p></div>
      <CategoryArt icon={icon} large />
    </section>
    <div className="metric-strip">
      <div><strong>{all.length}</strong><span>Records</span></div>
      {value > 0 && <div><strong>{formatValue(value)}</strong><span>{category === "Insurance" ? "Total cover" : "Recorded value"}</span></div>}
      <div><strong>{docs}</strong><span>Documents</span></div>
      <div className={all.some(r => r.review) ? "review-metric" : ""}><strong>{all.filter(r => r.review).length}</strong><span>To review</span></div>
    </div>
    <label className="search-box"><Icon name="search" /><input value={query} onChange={e => setQuery(e.target.value)} placeholder={`Search ${category.toLowerCase()}`} /></label>
    <div className="filter-row">{["All", "Needs review", "With documents"].map(f => <AppButton key={f} className={filter === f ? "filter-chip active" : "filter-chip"} onClick={() => setFilter(f)}>{f}</AppButton>)}</div>
    <div className="collection-tools"><span>{items.length} {items.length === 1 ? "record" : "records"}</span><div><AppButton className="tool-button" onClick={() => setSort(sort === "Recent" ? "Name" : sort === "Name" ? "Review first" : "Recent")}><Icon name="sort" size={18} /> {sort}</AppButton><AppButton className="icon-button small" onClick={() => setCompact(!compact)} ariaLabel="Toggle list view"><Icon name={compact ? "grid" : "list"} size={19} /></AppButton></div></div>
    {items.length === 0 ? <div className="empty-state"><CategoryArt icon={icon} large /><h2>{all.length ? "No records match" : `No ${category.toLowerCase()} yet`}</h2><p>{all.length ? "Try changing your search or filters." : `Add the first record for ${family}.`}</p><AppButton className="primary-button" onClick={openAdd}><Icon name="plus" /> Add record</AppButton></div> :
      <div className={compact ? "records-list compact" : "records-list"}>{items.map(item => <RecordCard key={item.id} item={item} icon={icon} compact={compact} onView={() => go({ name: "detail", id: item.id })} onMove={() => openMove(item.id)} />)}</div>}
    <AppButton className="fab" onClick={openAdd}><Icon name="plus" /><span>Add record</span></AppButton>
  </main>;
}

function collectionDescription(category: string) {
  const map: Record<string, string> = {
    Property: "Homes, land and workspaces — with the people and papers connected to each.",
    "Bank Accounts": "Accounts, deposits, nominations and the documents your family may need.",
    Insurance: "Protection records, cover details, renewals and the people connected to them.",
    Investments: "Investments, holdings, nominations and important statements in one view.",
    Medical: "Health profiles, prescriptions, doctors and practical emergency information.",
    "Documents Vault": "Important family documents, linked to the right people and records.",
  };
  return map[category] || `Keep your family's ${category.toLowerCase()} information clear and easy to find.`;
}

function RecordCard({ item, icon, compact, onView, onMove }: { item: RecordItem; icon: string; compact: boolean; onView: () => void; onMove: () => void }) {
  return <article className={compact ? "record-card compact" : "record-card"}>
    <div className="record-visual"><CategoryArt icon={icon} />{item.review && <span className="status-tag"><Icon name="alert" size={14} /> Review</span>}</div>
    <div className="record-main">
      <div className="record-title"><div><h3>{item.name}</h3><p>{item.subtitle}</p></div><AppButton className="icon-button small" onClick={onMove} ariaLabel={`Options for ${item.name}`}><Icon name="dots" /></AppButton></div>
      {!compact && <>
        {item.value !== undefined && <div className="value-row"><span>{item.category === "Insurance" ? "Cover amount" : item.category === "Bank Accounts" ? "Recorded balance" : "Recorded value"}</span><strong>{formatValue(item.value)}</strong></div>}
        <div className="record-facts"><span><Icon name="users" size={17} /><small>{item.category === "Medical" ? "Person / group" : item.category === "Insurance" ? "Covered / linked to" : "Owner / holder"}</small><b>{item.meta}</b></span><span><Icon name="fileSearch" size={17} /><small>{item.documents} document entries</small><b>{item.secondary}</b></span></div>
        {item.review && <div className="review-note"><Icon name="alert" size={18} /><span><small>Why this needs attention</small><b>{item.review}</b></span></div>}
      </>}
      <AppButton className="view-button" onClick={onView}>View details <Icon name="chevron" size={18} /></AppButton>
    </div>
  </article>;
}

function Detail({ item, go, openMove }: { item: RecordItem; go: (s: Screen) => void; openMove: () => void }) {
  const [section, setSection] = useState("Kya Hai");
  const sections = ["Kya Hai", "Kya Karna Hai", "Kaun Karega", "Precautions", "History"];
  return <main className="content detail-page">
    <section className="detail-summary">
      <CategoryArt icon={item.category === "Property" ? "building" : item.category === "Bank Accounts" ? "bank" : item.category === "Insurance" ? "shield" : item.category === "Medical" ? "medical" : "folder"} large />
      <span className="eyebrow">{item.category}</span><h1>{item.name}</h1><p>{item.subtitle}</p>
      {item.value !== undefined && <div className="detail-value"><span>{item.category === "Insurance" ? "Cover amount" : "Recorded value"}</span><strong>{formatValue(item.value)}</strong><small>Family-provided information</small></div>}
      <div className="summary-actions"><AppButton className="primary-button"><Icon name="fileSearch" /> Documents ({item.documents})</AppButton><AppButton className="secondary-button" onClick={openMove}><Icon name="family" /> Move</AppButton></div>
    </section>
    {item.review && <div className="attention-banner"><Icon name="alert" /><span><b>Needs your attention</b><small>{item.review}</small></span></div>}
    <div className="section-select"><span><small>Viewing section</small><b>{section}</b></span><Icon name="down" /></div>
    <div className="section-scroll">{sections.map(s => <AppButton key={s} className={section === s ? "section-chip active" : "section-chip"} onClick={() => setSection(s)}>{s}</AppButton>)}</div>
    <DetailSection section={section} item={item} />
    <AppButton className="text-button" onClick={() => go({ name: "collection", category: item.category })}><Icon name="back" /> Back to {item.category}</AppButton>
  </main>;
}

function DetailSection({ section, item }: { section: string; item: RecordItem }) {
  if (section === "Kya Hai") return <div className="detail-stack">
    <InfoCard title="Record details" icon="building" rows={[["Type", item.category === "Property" ? "Residential apartment" : item.category], ["Location / reference", item.subtitle], ["Recorded value", formatValue(item.value) || "Not recorded"]]} />
    <InfoCard title="Ownership & people" icon="users" rows={[["Owner / account holder", item.meta], ["Nominee", item.category === "Property" ? "Not the same as legal heir" : item.secondary], ["Legal heir information", item.category === "Property" ? "Recorded separately" : "Not applicable"]]} />
    <InfoCard title={`Related documents · ${item.documents}`} icon="folder" rows={item.category === "Property" ? [["Sale deed", "Original located · copy saved"], ["Registration", "Saved 14 May 2025"], ["Property tax", "FY 2024–25 receipt"]] : [["Primary document", "Saved securely in this prototype"], ["Latest statement", "Updated May 2025"]]} />
    <InfoCard title="Linked records" icon="map" rows={item.category === "Property" ? [["Loan", "HDFC Home Loan ••1930"], ["Insurance", "ICICI Lombard Home Protect"], ["Society maintenance", "Lakeview Heights CHS"]] : [["Family member", item.meta], ["Related category", item.category]]} />
  </div>;
  if (section === "Kya Karna Hai") return <div className="detail-stack"><InfoCard title="Open actions" icon="alert" rows={[[item.review || "Annual information check", item.review ? "Needs attention" : "Due 30 Jun 2025"], ["Confirm document location", "Assigned to Prashant"], ["Review connected people", "Suggested once a year"]]} /><div className="reassurance"><Icon name="shield" /><p>This is an information-completeness check, not legal verification or a guarantee of protection.</p></div></div>;
  if (section === "Kaun Karega") return <div className="detail-stack"><PersonRow initials="PS" name="Prashant Sharma" role="Owner · Responsible for annual review" /><PersonRow initials="MS" name="Meera Sharma" role="Family support contact" /><PersonRow initials="RM" name="Adv. Rakesh Mehta" role="Property lawyer · Professional contact" /></div>;
  if (section === "Precautions") return <div className="detail-stack"><InfoCard title="Important handling notes" icon="shield" rows={[["Original documents", "Bank locker B-42; do not remove without noting it"], ["Sharing", "Ask Prashant before sharing outside the family"], ["Important distinction", "Owner, nominee, legal heir and support contact are separate roles"]]} /></div>;
  return <div className="timeline"><Timeline date="Today, 10:42 AM" text="Information reviewed" person="Prashant Sharma" /><Timeline date="14 May 2025" text="Sale deed linked to this record" person="Meera Sharma" /><Timeline date="02 Feb 2025" text="Moved from Personal Records to Prashant’s Family" person="Prashant Sharma" /></div>;
}

function InfoCard({ title, icon, rows }: { title: string; icon: string; rows: string[][] }) {
  return <section className="info-card"><div className="info-card-title"><span><Icon name={icon} /></span><h3>{title}</h3><Icon name="chevron" size={18} /></div>{rows.map(([label, value]) => <div className="info-row" key={label}><span>{label}</span><b>{value}</b></div>)}</section>;
}
function PersonRow({ initials, name, role }: { initials: string; name: string; role: string }) { return <div className="person-row"><span>{initials}</span><div><b>{name}</b><small>{role}</small></div><Icon name="chevron" /></div>; }
function Timeline({ date, text, person }: { date: string; text: string; person: string }) { return <div className="timeline-row"><i /><div><small>{date}</small><b>{text}</b><span>{person}</span></div></div>; }

function Home({ go }: { go: (s: Screen) => void }) {
  return <main className="content home-page">
    <section className="organise-card"><span className="eyebrow gold">A LITTLE PROGRESS GOES A LONG WAY</span><h1>What would you like to organise?</h1><AppButton className="primary-button" onClick={() => go({ name: "categories" })}>Browse 26 categories <Icon name="chevron" /></AppButton></section>
    <div className="quick-grid">{[["Scan document", "scan"], ["Add record", "plus"], ["Find information", "search"], ["Family support", "support"]].map(([label, icon]) => <AppButton key={label} className="quick-action" onClick={() => label === "Family support" ? go({ name: "more" }) : label === "Find information" ? go({ name: "categories" }) : undefined}><span><Icon name={icon} /></span><b>{label}</b></AppButton>)}</div>
    <div className="section-heading"><div><span className="eyebrow">CONTINUE WHERE YOU LEFT OFF</span><h2>Powai Home</h2></div></div>
    <AppButton className="continue-card" onClick={() => go({ name: "collection", category: "Property" })}><CategoryArt icon="building" large /><div><span>PROPERTY · 6 OF 8 DETAILS</span><b>Finish connecting your property papers</b><small>About 3 minutes</small></div><Icon name="chevron" /></AppButton>
    <div className="section-heading"><div><span className="eyebrow">FAMILY READINESS</span><h2>Your information at a glance</h2></div><span className="score">68%</span></div>
    <div className="readiness-card"><div className="progress"><i /></div>{[["Key documents located", "18 of 24"], ["People & responsibilities", "9 of 14"], ["Review dates recorded", "12 of 20"]].map(([a,b]) => <div className="check-row" key={a}><Icon name="check" /><span><b>{a}</b><small>{b}</small></span></div>)}<p>Readiness reflects information completeness only. It does not verify ownership, legal compliance or protection.</p></div>
    <div className="section-heading"><div><span className="eyebrow">COMING UP</span><h2>Actions & reminders</h2></div></div>
    <div className="mini-list"><div><Icon name="clock" /><span><b>Health plan renewal</b><small>Due in 24 days · Family Health Plan</small></span></div><div><Icon name="alert" /><span><b>Confirm legal heir information</b><small>Ancestral House</small></span></div></div>
  </main>;
}

function FamilyScreen({ go }: { go: (s: Screen) => void }) {
  const [mode, setMode] = useState("Map");
  const [selected, setSelected] = useState("Prashant");
  return <main className="content family-page">
    <div className="screen-title"><span className="eyebrow">RELATIONSHIPS, MADE CLEAR</span><h1>Family connections</h1><p>Explore people, assets and support — one branch at a time.</p></div>
    <div className="segmented"><AppButton className={mode === "Map" ? "active" : ""} onClick={() => setMode("Map")}>Family map</AppButton><AppButton className={mode === "Tree" ? "active" : ""} onClick={() => setMode("Tree")}>4-generation tree</AppButton></div>
    <label className="search-box"><Icon name="search" /><input placeholder="Find a person or asset" /></label>
    <div className="breadcrumbs">Prashant’s Family <Icon name="chevron" size={14} /> <b>{selected}</b></div>
    {mode === "Map" ? <div className="mindmap">
      <div className="map-controls"><AppButton className="icon-button small">+</AppButton><AppButton className="icon-button small">−</AppButton><AppButton className="tool-button">Reset</AppButton></div>
      <div className="connector c1" /><div className="connector c2" /><div className="connector c3" />
      <AppButton className="map-node family-node" onClick={() => setSelected("Sharma Family")}><span>SF</span><b>Sharma Family</b><small>4 members</small></AppButton>
      <AppButton className={selected === "Prashant" ? "map-node person-node selected" : "map-node person-node"} onClick={() => setSelected("Prashant")}><span>PS</span><b>Prashant</b><small>19 records</small></AppButton>
      <AppButton className="map-node category-node" onClick={() => setSelected("Property")}><Icon name="building" /><b>Property</b><small>10 records</small></AppButton>
      <AppButton className="map-node asset-node" onClick={() => go({ name: "collection", category: "Property" })}><b>Powai Home</b><small>Jointly owned</small></AppButton>
      <div className="map-hint">Pinch to zoom · Drag to pan · Tap to focus</div>
    </div> : <div className="tree-card">
      <div className="generation"><small>GENERATION 1</small><PersonRow initials="RS" name="Ramdas & Lata Sharma" role="Grandparents" /></div>
      <div className="generation"><small>GENERATION 2</small><PersonRow initials="VS" name="Vijay & Savita Sharma" role="Parents" /></div>
      <div className="generation"><small>GENERATION 3</small><PersonRow initials="PS" name="Prashant & Meera Sharma" role="Selected branch" /></div>
      <div className="generation"><small>GENERATION 4</small><PersonRow initials="RS" name="Rohan & Ananya Sharma" role="Children" /></div>
    </div>}
    <AppButton className="secondary-button full"><Icon name="list" /> View readable list</AppButton>
  </main>;
}

function Documents({ records, family, go }: { records: RecordItem[]; family: string; go: (s: Screen) => void }) {
  const docs = records.filter(r => r.category === "Documents Vault" && r.family === family);
  return <main className="content documents-page">
    <div className="screen-title"><span className="eyebrow">DOCUMENTS VAULT</span><h1>Find any important paper</h1><p>Search by document, category, family member or linked record.</p></div>
    <label className="search-box"><Icon name="search" /><input placeholder="Search documents" /></label>
    <div className="upload-card"><div><Icon name="scan" /><span><b>Add a document</b><small>Scan with camera or upload a file</small></span></div><AppButton className="primary-button"><Icon name="plus" /> Add</AppButton></div>
    <div className="filter-row"><AppButton className="filter-chip active">All files</AppButton><AppButton className="filter-chip">Property</AppButton><AppButton className="filter-chip">Insurance</AppButton></div>
    <div className="section-heading"><div><span className="eyebrow">RECENT FILES</span><h2>{docs.length} documents</h2></div><AppButton className="tool-button"><Icon name="filter" size={18} /> Filter</AppButton></div>
    <div className="document-list">{docs.map(doc => <AppButton key={doc.id} className="document-card" onClick={() => go({ name: "detail", id: doc.id })}><span className="pdf-icon">PDF</span><span><b>{doc.name}</b><small>{doc.subtitle}</small><em>{doc.meta}</em></span><Icon name="chevron" /></AppButton>)}</div>
  </main>;
}

function More() {
  const journeys = [["A family needs money urgently", "rupee", "See available information and trusted contacts"], ["A family member needs medical help", "medical", "Find health notes, doctors and insurance"], ["Locate an important document", "fileSearch", "Search linked papers and known locations"], ["Find a trusted professional", "support", "View lawyers, doctors and service providers"]];
  return <main className="content support-page"><div className="screen-title"><span className="eyebrow">FAMILY SUPPORT</span><h1>Help, when it matters</h1><p>Tijori connects the information and people your family has already recorded.</p></div><div className="support-hero"><Icon name="support" size={42} /><div><b>What does your family need?</b><small>Choose a situation to see practical next steps.</small></div></div><div className="journey-list">{journeys.map(([title, icon, desc]) => <AppButton className="journey-card" key={title}><span><Icon name={icon} /></span><div><b>{title}</b><small>{desc}</small></div><Icon name="chevron" /></AppButton>)}</div><div className="reassurance"><Icon name="shield" /><p>Tijori helps locate existing information. It does not provide personalised financial, medical or legal advice.</p></div><div className="settings-list"><div><b>Sharing & permissions</b><Icon name="chevron" /></div><div><b>Notifications</b><Icon name="chevron" /></div><div><b>Help & accessibility</b><Icon name="chevron" /></div></div></main>;
}

function Sheet({ title, children, onClose }: { title: string; children: React.ReactNode; onClose: () => void }) {
  return <div className="sheet-layer" role="dialog" aria-modal="true"><AppButton className="sheet-backdrop" onClick={onClose} ariaLabel="Close" /><section className="bottom-sheet"><div className="sheet-handle" /><div className="sheet-title"><h2>{title}</h2><AppButton className="icon-button" onClick={onClose}>×</AppButton></div>{children}</section></div>;
}

function FamilySheet({ current, records, select, close }: { current: string; records: RecordItem[]; select: (f: string) => void; close: () => void }) {
  return <Sheet title="Switch family" onClose={close}><p className="sheet-intro">Choose which family’s information you want to organise.</p><div className="family-options">{families.map((f, i) => {
    const count = records.filter(r => r.family === f).length;
    const review = records.filter(r => r.family === f && r.review).length;
    return <AppButton key={f} className={f === current ? "family-option selected" : "family-option"} onClick={() => select(f)}><span>{["P", "S", "A"][i]}</span><div><b>{f}</b><small>{count ? `${count} records · ${review} need review` : "No records yet · Ready to start"}</small></div>{f === current ? <Icon name="check" /> : <Icon name="chevron" />}</AppButton>;
  })}</div><AppButton className="secondary-button full"><Icon name="plus" /> Create another family</AppButton></Sheet>;
}

function MoveSheet({ item, step, setStep, destination, setDestination, close, confirm }: { item: RecordItem; step: number; setStep: (n: number) => void; destination: string; setDestination: (s: string) => void; close: () => void; confirm: () => void }) {
  if (step === 0) return <Sheet title={item.name} onClose={close}><div className="action-menu"><AppButton><Icon name="id" /> Edit record</AppButton><AppButton onClick={() => setStep(1)}><Icon name="family" /> Move to family <Icon name="chevron" /></AppButton><AppButton><Icon name="map" /> Locate in family map</AppButton></div></Sheet>;
  if (step === 1) return <Sheet title="Move to family" onClose={close}><div className="current-family"><small>CURRENTLY ORGANISED IN</small><b>{item.family}</b></div><p className="sheet-intro">Choose a destination family for <b>{item.name}</b>.</p><div className="family-options">{families.filter(f => f !== item.family).map(f => <AppButton key={f} className={destination === f ? "family-option selected" : "family-option"} onClick={() => setDestination(f)}><span>{f.charAt(0)}</span><div><b>{f}</b><small>Available destination</small></div>{destination === f && <Icon name="check" />}</AppButton>)}</div><div className="explain-box">Moving changes where this record is organised. Ownership, nominees and sharing permissions remain unchanged.</div><AppButton className="primary-button full" onClick={() => destination && setStep(2)} disabled={!destination}>Preview move</AppButton></Sheet>;
  return <Sheet title="Confirm this move" onClose={close}><div className="move-preview"><div><span>{item.family.charAt(0)}</span><small>From</small><b>{item.family}</b></div><Icon name="chevron" /><div><span>{destination.charAt(0)}</span><small>To</small><b>{destination}</b></div></div><div className="preview-record"><Icon name={item.category === "Property" ? "building" : "folder"} /><span><b>{item.name}</b><small>{item.category} · Ownership unchanged</small></span></div><div className="explain-box">This will not transfer legal ownership or give family members access. Sharing is a separate action.</div><div className="sheet-actions"><AppButton className="secondary-button" onClick={() => setStep(1)}>Back</AppButton><AppButton className="primary-button" onClick={confirm}>Confirm move</AppButton></div></Sheet>;
}

function AddSheet({ category, close, save }: { category: string; close: () => void; save: (name: string, subtitle: string) => void }) {
  const [step, setStep] = useState(0);
  const [name, setName] = useState("");
  const [subtitle, setSubtitle] = useState("");
  const [error, setError] = useState("");
  const steps = ["Choose", "Details", "Documents", "People", "Review"];
  const advance = () => {
    if (!name.trim() || !subtitle.trim()) { setError("Please add a name and reference details before continuing."); return; }
    setError("");
    if (step === 4) save(name.trim(), subtitle.trim());
    else setStep(Math.min(4, step + 1));
  };
  return <Sheet title={`Add ${category === "Property" ? "property" : "record"}`} onClose={close}><div className="stepper">{steps.map((s, i) => <span className={i <= step ? "active" : ""} key={s}><i>{i < step ? "✓" : i + 1}</i><small>{s}</small></span>)}</div>{step === 0 ? <div className="add-options"><AppButton onClick={() => setStep(1)}><Icon name="plus" /><span><b>Add manually</b><small>Enter details step by step</small></span><Icon name="chevron" /></AppButton><AppButton onClick={() => setStep(1)}><Icon name="scan" /><span><b>Scan document</b><small>Capture, crop and review extracted details</small></span><Icon name="chevron" /></AppButton><AppButton onClick={() => setStep(1)}><Icon name="upload" /><span><b>Upload document</b><small>PDF, JPG or PNG</small></span><Icon name="chevron" /></AppButton></div> : <div className="form-demo"><label><span>Record name <b>Required</b></span><input value={name} onChange={e => setName(e.target.value)} placeholder={category === "Property" ? "e.g. Bandra Apartment" : `e.g. My ${category}`} /></label><label><span>{category === "Property" ? "Location" : "Reference details"} <b>Required</b></span><input value={subtitle} onChange={e => setSubtitle(e.target.value)} placeholder={category === "Property" ? "Area, city" : "Enter information"} /></label><label><span>Notes <em>Optional</em></span><textarea placeholder="Anything your family should know" /></label>{error && <div className="validation-message"><Icon name="alert" />{error}</div>}<div className="form-note"><Icon name="shield" /> {step === 4 ? "Review complete. Saving will update this collection." : "You’ll review all information before saving."}</div><div className="sheet-actions"><AppButton className="secondary-button" onClick={close}>Save draft</AppButton><AppButton className="primary-button" onClick={advance}>{step === 4 ? "Save record" : "Continue"}</AppButton></div></div>}</Sheet>;
}

export default function App() {
  const [screen, setScreen] = useState<Screen>({ name: "categories" });
  const [history, setHistory] = useState<Screen[]>([]);
  const [family, setFamily] = useState(families[0]);
  const [records, setRecords] = useState(initialRecords);
  const [familySheet, setFamilySheet] = useState(false);
  const [moveId, setMoveId] = useState<string | null>(null);
  const [moveStep, setMoveStep] = useState(0);
  const [destination, setDestination] = useState("");
  const [addOpen, setAddOpen] = useState(false);
  const [toast, setToast] = useState("");
  const go = (next: Screen) => { setHistory(h => [...h, screen]); setScreen(next); window.scrollTo(0, 0); };
  const back = () => { const prev = history[history.length - 1] || { name: "categories" as const }; setHistory(h => h.slice(0, -1)); setScreen(prev); window.scrollTo(0, 0); };
  const currentItem = screen.name === "detail" ? records.find(r => r.id === screen.id) : undefined;
  const moving = moveId ? records.find(r => r.id === moveId) : undefined;
  const pageTitle = screen.name === "collection" ? screen.category : screen.name === "detail" ? currentItem?.category : undefined;
  const currentNav = ["collection", "detail"].includes(screen.name) ? "categories" : screen.name;
  const confirmMove = () => {
    if (!moving || !destination) return;
    const previous = moving.family;
    setRecords(rs => rs.map(r => r.id === moving.id ? { ...r, family: destination } : r));
    setMoveId(null); setMoveStep(0); setDestination(""); setToast(`${moving.name} moved to ${destination}`);
    if (screen.name === "detail") setScreen({ name: "collection", category: moving.category });
    window.setTimeout(() => setToast(""), 5000);
    sessionStorage.setItem("lastMove", JSON.stringify({ id: moving.id, previous }));
  };
  const undo = () => {
    const last = sessionStorage.getItem("lastMove");
    if (last) { const { id, previous } = JSON.parse(last); setRecords(rs => rs.map(r => r.id === id ? { ...r, family: previous } : r)); setToast("Move undone"); sessionStorage.removeItem("lastMove"); window.setTimeout(() => setToast(""), 3000); }
  };
  return <div className="app-shell">
    <div className="phone-frame">
      <Header family={family} onFamily={() => setFamilySheet(true)} onBack={["collection", "detail"].includes(screen.name) ? back : undefined} title={pageTitle} />
      {screen.name === "categories" && <Categories family={family} records={records} go={go} />}
      {screen.name === "collection" && <Collection category={screen.category} family={family} records={records} go={go} openMove={id => { setMoveId(id); setMoveStep(0); }} openAdd={() => setAddOpen(true)} />}
      {screen.name === "detail" && currentItem && <Detail item={currentItem} go={go} openMove={() => { setMoveId(currentItem.id); setMoveStep(1); }} />}
      {screen.name === "home" && <Home go={go} />}
      {screen.name === "family" && <FamilyScreen go={go} />}
      {screen.name === "documents" && <Documents records={records} family={family} go={go} />}
      {screen.name === "more" && <More />}
      <BottomNav current={currentNav} go={go} />
      {familySheet && <FamilySheet current={family} records={records} close={() => setFamilySheet(false)} select={f => { setFamily(f); setFamilySheet(false); setScreen({ name: "categories" }); setHistory([]); }} />}
      {moving && <MoveSheet item={moving} step={moveStep} setStep={setMoveStep} destination={destination} setDestination={setDestination} close={() => { setMoveId(null); setMoveStep(0); setDestination(""); }} confirm={confirmMove} />}
      {addOpen && <AddSheet category={screen.name === "collection" ? screen.category : "record"} close={() => setAddOpen(false)} save={(name, subtitle) => {
        const category = screen.name === "collection" ? screen.category : "Documents Vault";
        const record: RecordItem = { id: `${category}-${Date.now()}`, category, name, subtitle, meta: "Details to complete", secondary: "Added just now", documents: 0, family };
        setRecords(rs => [record, ...rs]); setAddOpen(false); setToast(`${name} saved to ${category}`); window.setTimeout(() => setToast(""), 4000);
      }} />}
      {toast && <div className="toast"><Icon name="check" /><span>{toast}</span>{toast.includes("moved") && <AppButton onClick={undo}>Undo</AppButton>}</div>}
    </div>
  </div>;
}
