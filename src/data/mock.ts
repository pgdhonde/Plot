import type {
  ActionTemplate,
  Bill,
  Category,
  Decision,
  Domain,
  FamilyRecord,
  Journey,
  Person,
  PriorityItem,
  ReadinessDimension,
  TriggerItem,
} from "./types";

export const FAMILY = {
  name: "The Mehta Family",
  tagline: "Mumbai · Bengaluru · 3 generations · 2 households",
  members: 7,
  readiness: 74,
};

export const LAYERS = [
  { id: "kya", name: "Kya Hai", q: "What do we have?", role: "Knowledge & Asset Graph", accent: "text-kya", bg: "bg-kya-soft", dot: "bg-kya" },
  { id: "karna", name: "Karna Hai", q: "What can we do?", role: "Possibility & Decision Engine", accent: "text-karna", bg: "bg-karna-soft", dot: "bg-karna" },
  { id: "kaun", name: "Kaun Karega", q: "Who can make it happen?", role: "Execution & Trusted Network", accent: "text-kaun", bg: "bg-kaun-soft", dot: "bg-kaun" },
  { id: "kab", name: "Kab", q: "When should we act?", role: "Trigger, Timeline & Continuity", accent: "text-kab", bg: "bg-kab-soft", dot: "bg-kab" },
] as const;

export const DOMAINS: Domain[] = [
  { id: "money", name: "Money & Protection", blurb: "Banks, investments, insurance, loans", icon: "Landmark", accent: "text-emerald-700", tint: "bg-emerald-50" },
  { id: "property", name: "Property & Assets", blurb: "Homes, land, vehicles, valuables", icon: "Home", accent: "text-sky-700", tint: "bg-sky-50" },
  { id: "tax", name: "Tax & Reporting", blurb: "Returns, filings, compliance", icon: "ReceiptText", accent: "text-indigo-700", tint: "bg-indigo-50" },
  { id: "business", name: "Business & Ownership", blurb: "Companies, shares, agreements", icon: "Briefcase", accent: "text-amber-700", tint: "bg-amber-50" },
  { id: "legal", name: "Legal & Continuity", blurb: "Wills, nominations, powers of attorney", icon: "Scale", accent: "text-rose-700", tint: "bg-rose-50" },
  { id: "people", name: "People & Network", blurb: "Family, advisors, service providers", icon: "Users", accent: "text-teal-700", tint: "bg-teal-50" },
  { id: "health", name: "Health & Care", blurb: "Records, insurance, directives", icon: "HeartPulse", accent: "text-fuchsia-700", tint: "bg-fuchsia-50" },
  { id: "digital", name: "Digital, Memories & Life", blurb: "Accounts, subscriptions, memories", icon: "Cloud", accent: "text-violet-700", tint: "bg-violet-50" },
];

// Representative slice of the 82-category dictionary (counts summarised per domain).
export const CATEGORIES: Category[] = [
  // Money & Protection (11)
  cat("bank-accounts", "money", "Bank Accounts", "Track every savings, current & joint account the family holds.", ["Passbook", "Statement", "Cheque book"], ["Account no.", "IFSC", "Nominee", "Balance band"], "Each adult", 6),
  cat("fixed-deposits", "money", "Fixed Deposits", "Term deposits with maturity dates and nominees.", ["FD advice", "Receipt"], ["Principal", "Maturity date", "Rate", "Nominee"], "Owner", 4),
  cat("mutual-funds", "money", "Mutual Funds & Equity", "Holdings across folios, demat and SIPs.", ["CAS", "Demat statement"], ["Folio", "Scheme", "Units", "Value band"], "Owner", 9),
  cat("life-insurance", "money", "Life Insurance", "Term and endowment cover with nominee mapping.", ["Policy document", "Premium receipt"], ["Policy no.", "Sum assured", "Nominee", "Premium date"], "Policyholder", 3),
  cat("health-insurance", "money", "Health Insurance", "Family floater and individual mediclaim.", ["Policy", "Card", "Network list"], ["Sum insured", "Members", "Renewal", "TPA"], "Proposer", 2),
  cat("loans", "money", "Loans & EMIs", "Home, vehicle and personal loans with EMI calendar.", ["Sanction letter", "Amortisation"], ["Outstanding", "EMI", "Tenure", "Lender"], "Borrower", 3),
  cat("pension-nps", "money", "Pension & NPS", "Retirement corpus and annuity plans.", ["PRAN", "Statement"], ["PRAN", "Corpus band", "Nominee"], "Member", 2),
  // Property & Assets (8)
  cat("residential", "property", "Residential Property", "Owned and ancestral homes with title docs.", ["Sale deed", "Tax receipt", "Society NOC"], ["Address", "Area", "Ownership %", "Value band"], "Owners", 3),
  cat("land", "property", "Land & Plots", "Agricultural and non-agricultural land parcels.", ["7/12 extract", "Mutation"], ["Survey no.", "Area", "Use", "Nominee"], "Owners", 2),
  cat("vehicles", "property", "Vehicles", "Cars and two-wheelers with insurance & servicing.", ["RC", "Insurance", "PUC"], ["Reg no.", "Model", "Insurance renewal"], "Registered owner", 3),
  cat("valuables", "property", "Jewellery & Valuables", "High-value items with location and insurance notes.", ["Invoice", "Valuation"], ["Item", "Location", "Insured?", "Value band"], "Custodian", 5),
  // Tax & Reporting (8)
  cat("itr", "tax", "Income Tax Returns", "Filed returns, acknowledgements and refunds.", ["ITR-V", "Form 16", "26AS"], ["AY", "Filed date", "Refund", "Preparer"], "Taxpayer", 4),
  cat("gst", "tax", "GST & Business Filings", "GST returns for family business entities.", ["GSTR filings", "Challans"], ["GSTIN", "Period", "Status"], "Accountant", 2),
  cat("advance-tax", "tax", "Advance Tax & TDS", "Quarterly advance tax and TDS tracking.", ["Challans", "26AS"], ["Quarter", "Amount", "Due"], "CA", 3),
  // Business & Ownership (8)
  cat("company", "business", "Company & Directorships", "Entities where family members are directors / shareholders.", ["MOA/AOA", "Shareholding"], ["Entity", "Role", "Holding %", "ROC status"], "Director", 2),
  cat("partnerships", "business", "Partnerships & LLP", "Partnership stakes and agreements.", ["Deed", "Capital account"], ["Firm", "Share", "Capital"], "Partner", 1),
  // Legal & Continuity (11)
  cat("will", "legal", "Wills & Testaments", "Registered wills, codicils and executor details.", ["Will", "Codicil"], ["Testator", "Executor", "Last updated", "Witnesses"], "Testator", 2),
  cat("nominations", "legal", "Nominations & Beneficiaries", "Consolidated nominee view across all assets.", ["Nomination forms"], ["Asset", "Nominee", "Share %", "Verified?"], "Owner", 12),
  cat("poa", "legal", "Power of Attorney", "General and specific PoAs with scope & validity.", ["PoA deed"], ["Grantor", "Attorney", "Scope", "Validity"], "Grantor", 2),
  cat("estate-plan", "legal", "Estate & Succession Plan", "Overall succession roadmap and family charter.", ["Charter", "Trust deed"], ["Structure", "Trustees", "Review date"], "Family", 1),
  // People & Network (9)
  cat("family", "people", "Family Members", "Everyone in the family tree with roles & dependencies.", ["ID proofs"], ["Name", "Relation", "DOB", "Dependents"], "Family", 7),
  cat("advisors", "people", "Advisors & Professionals", "CA, lawyer, banker, doctor and more.", ["Engagement letter"], ["Name", "Specialty", "Firm", "Since"], "Family", 6),
  cat("service", "people", "Service Providers", "Household help, maintenance, utilities contacts.", ["Agreements"], ["Name", "Service", "Contact"], "Household", 4),
  // Health & Care (5)
  cat("medical-records", "health", "Medical Records", "Conditions, prescriptions and reports per member.", ["Reports", "Prescriptions"], ["Member", "Condition", "Doctor", "Last visit"], "Each member", 8),
  cat("directives", "health", "Care Directives", "Advance directives and emergency instructions.", ["Directive", "DNR"], ["Member", "Wishes", "Proxy"], "Member", 2),
  // Digital, Memories & Life (22)
  cat("digital-accounts", "digital", "Digital Accounts", "Email, cloud, financial logins with recovery info (never raw passwords).", ["Recovery notes"], ["Service", "Login hint", "Recovery", "2FA?"], "Owner", 14),
  cat("subscriptions", "digital", "Subscriptions", "Recurring digital & lifestyle subscriptions.", ["Invoices"], ["Service", "Plan", "Renewal", "Amount"], "Owner", 11),
  cat("memories", "digital", "Memories & Legacy", "Photos, letters and messages to pass on.", ["Albums", "Letters"], ["Title", "For whom", "Release trigger"], "Family", 6),
];

export function domainCategoryCount(domain: string): number {
  const spec: Record<string, number> = {
    money: 11, property: 8, tax: 8, business: 8, legal: 11, people: 9, health: 5, digital: 22,
  };
  return spec[domain] ?? 0;
}

export const PEOPLE: Person[] = [
  person("p-raj", "Rajesh Mehta", "owner", "Patriarch · 68", true, "full", "bg-amber-500", ["sell", "pledge", "renew"], "+91 98XXX 10001"),
  person("p-sun", "Sunita Mehta", "spouse", "Matriarch · 63", true, "full", "bg-rose-500", ["renew", "claim"], "+91 98XXX 10002"),
  person("p-arj", "Arjun Mehta", "child", "Son · 38 · Bengaluru", true, "full", "bg-sky-500", ["sell", "rent", "pledge", "file-tax"], "+91 98XXX 10003"),
  person("p-nee", "Neha Mehta", "child", "Daughter · 34 · Mumbai", true, "limited", "bg-violet-500", ["claim", "renew"], "+91 98XXX 10004"),
  person("p-ca", "Priya Nair", "advisor", "Chartered Accountant", true, "limited", "bg-indigo-500", ["file-tax", "advance-tax"], "+91 99XXX 20001"),
  person("p-law", "Vikram Shah", "advisor", "Family Lawyer", true, "limited", "bg-emerald-600", ["will", "poa", "succession"], "+91 99XXX 20002"),
  person("p-bank", "HDFC Relationship Mgr", "professional", "Private Banker", false, "view", "bg-teal-600", ["pledge", "renew"], "+91 99XXX 20003"),
  person("p-doc", "Dr. Anand Rao", "professional", "Family Physician", false, "none", "bg-fuchsia-600", ["claim"], "+91 99XXX 20004"),
];

export const RECORDS: FamilyRecord[] = [
  rec("r-flat", "residential", "Bandra Apartment", "3BHK · Mumbai · jointly held", "healthy", "₹ 4.2 Cr band", "p-raj", "2026-09-12", ["ancestral-adjacent", "jointly-held"],
    [rel("INSURED_BY", "r-homeins", "Home Insurance 2026"), rel("FINANCED_BY", "r-homeloan", "Home Loan (closed)"), rel("ADVISED_BY", "p-law", "Vikram Shah")],
    ["sell", "rent", "pledge"]),
  rec("r-land", "land", "Nashik Farmland", "4.2 acres · agricultural", "attention", "₹ 1.1 Cr band", "p-raj", "2026-05-02", ["title-pending", "ancestral"],
    [rel("ADVISED_BY", "p-law", "Vikram Shah"), rel("DEPENDS_ON", "r-mutation", "Mutation entry pending")],
    ["sell", "pledge"]),
  rec("r-fd", "fixed-deposits", "HDFC Fixed Deposit", "Maturing in 23 days · auto-renew off", "attention", "₹ 18.5 L", "p-sun", "2026-09-28", ["maturing-soon"],
    [rel("HELD_AT", "p-bank", "HDFC Bank"), rel("NOMINEE_OF", "p-nee", "Neha Mehta")],
    ["renew", "pledge"]),
  rec("r-term", "life-insurance", "Term Life Cover", "₹ 2 Cr · premium due Nov 14", "healthy", "₹ 2 Cr cover", "p-raj", "2026-08-01", ["protection"],
    [rel("NOMINEE_OF", "p-sun", "Sunita Mehta")],
    ["renew", "claim"]),
  rec("r-health", "health-insurance", "Family Floater", "Covers 4 · renewal in 41 days", "healthy", "₹ 25 L SI", "p-raj", "2026-09-01", ["floater"],
    [rel("ADVISED_BY", "p-bank", "HDFC RM")],
    ["renew", "claim"]),
  rec("r-mf", "mutual-funds", "Equity MF Portfolio", "7 schemes · 3 SIPs active", "healthy", "₹ 86 L band", "p-arj", "2026-09-20", ["long-term"],
    [rel("NOMINEE_OF", "p-nee", "Neha Mehta")],
    ["pledge", "sell"]),
  rec("r-company", "company", "Mehta Trading Pvt Ltd", "Director · 60% holding", "attention", "60% stake", "p-raj", "2026-07-15", ["succession-gap"],
    [rel("ADVISED_BY", "p-ca", "Priya Nair"), rel("DEPENDS_ON", "r-will", "Will update pending")],
    ["succession", "pledge"]),
  rec("r-will", "will", "Rajesh Mehta — Will", "Registered 2021 · needs review", "risk", "Updated 2021", "p-raj", "2021-03-10", ["stale", "critical"],
    [rel("ADVISED_BY", "p-law", "Vikram Shah")],
    ["will", "succession"]),
  rec("r-itr", "itr", "ITR AY 2025-26", "Filed · refund received", "healthy", "₹ 42,300 refund", "p-raj", "2026-07-28", ["filed"],
    [rel("ADVISED_BY", "p-ca", "Priya Nair")],
    ["file-tax", "advance-tax"]),
  rec("r-digital", "digital-accounts", "Primary Email & Cloud", "Recovery set · 2FA on", "healthy", "Recovery ready", "p-raj", "2026-09-05", ["secured", "no-raw-password"],
    [rel("NOMINEE_OF", "p-arj", "Arjun Mehta")],
    []),
];

export const ACTIONS: ActionTemplate[] = [
  action("sell", "Sell / Transfer", "Sell", "Convert a property or holding to cash or transfer ownership.", ["property", "money", "business"],
    ["Confirm clear title & dues", "Get valuation", "Prepare documents", "Identify buyer / broker", "Execute & update records"], ["owner", "advisor", "professional"]),
  action("rent", "Rent / Lease Out", "Rent", "Put a property on rent and manage the agreement.", ["property"],
    ["Set rent & terms", "Prepare agreement", "Verify tenant", "Register & handover"], ["owner", "advisor"]),
  action("pledge", "Pledge / Borrow Against", "Pledge", "Use an asset as collateral to raise funds.", ["property", "money", "business"],
    ["Check lender eligibility", "Valuation", "Sanction & terms", "Lien marking"], ["owner", "professional"]),
  action("renew", "Renew / Reinvest", "Renew", "Renew a policy or reinvest a maturing instrument.", ["money", "property"],
    ["Review current terms", "Compare options", "Decide reinvest / renew", "Confirm nominee"], ["owner", "spouse", "advisor"]),
  action("claim", "Make a Claim", "Claim", "File an insurance or benefit claim.", ["money", "health"],
    ["Gather documents", "Notify insurer / TPA", "Submit claim", "Track settlement"], ["owner", "spouse", "professional"]),
  action("file-tax", "File a Return", "File", "Prepare and file an income tax return.", ["tax"],
    ["Collect 26AS & proofs", "Compute liability", "File return", "e-Verify"], ["owner", "advisor"]),
  action("succession", "Plan Succession", "Plan", "Set up or update inheritance and succession.", ["legal", "business", "property"],
    ["Map assets & nominees", "Draft / update will", "Confirm executor", "Register & communicate"], ["owner", "advisor"]),
  action("will", "Create / Update Will", "Draft", "Create or revise a registered will.", ["legal"],
    ["Review current will", "Update bequests", "Confirm witnesses", "Register"], ["owner", "advisor"]),
];

export const TRIGGERS: TriggerItem[] = [
  trig("t-fd", "date", "HDFC FD matures", "₹18.5L FD matures — decide renew or reinvest.", "in 23 days", "soon", "r-fd"),
  trig("t-term", "date", "Term life premium due", "₹48,000 premium for ₹2Cr cover.", "Nov 14, 2026", "soon", "r-term"),
  trig("t-health", "date", "Family floater renewal", "Renew before cover lapses.", "in 41 days", "upcoming", "r-health"),
  trig("t-adv", "date", "Advance tax Q3", "Pay Q3 advance tax instalment.", "Dec 15, 2026", "upcoming"),
  trig("t-will", "condition", "Will review overdue", "Will last updated 2021 — review recommended every 3 years.", "overdue", "soon", "r-will"),
  trig("t-mutation", "condition", "Nashik land mutation", "Mutation entry still pending at tehsildar.", "pending 90+ days", "soon", "r-land"),
  trig("t-handover", "continuity", "Continuity handover check", "Confirm Arjun can access critical records if needed.", "quarterly", "upcoming"),
  trig("t-birthday", "life-event", "Neha turns 35", "Review her nominee & access level.", "Mar 2027", "future"),
];

export const BILLS: Bill[] = [
  bill("b-elec", "Electricity — Bandra", "Utilities", "₹ 4,210", "Oct 8", "due", false),
  bill("b-society", "Society Maintenance", "Property", "₹ 12,500", "Oct 10", "scheduled", true),
  bill("b-emi", "Car Loan EMI", "Loans", "₹ 22,900", "Oct 5", "scheduled", true),
  bill("b-net", "Broadband + OTT", "Digital", "₹ 2,399", "Oct 12", "due", false),
  bill("b-prem", "Term Life Premium", "Insurance", "₹ 48,000", "Nov 14", "scheduled", false),
  bill("b-school", "School Fees — Q3", "Family", "₹ 1,10,000", "Oct 20", "due", false),
];

export const DECISIONS: Decision[] = [
  dec("d-fd", "Renew or reinvest the maturing FD?", "₹18.5L HDFC FD matures in 23 days. Rates have moved; equity allocation is below target.", ["Renew at new rate", "Move to debt fund", "Partial reinvest in equity"], "Rajesh + CA", "karna"),
  dec("d-will", "Update the 2021 will?", "Company holding changed and a new grandchild was born. Executor should be reconfirmed.", ["Add codicil", "Full re-draft", "Defer with note"], "Rajesh + Lawyer", "kaun"),
  dec("d-land", "Resolve Nashik land title before any sale", "Mutation entry pending; blocks sale & pledge options.", ["Push tehsildar follow-up", "Engage local advocate"], "Lawyer", "kya"),
];

export const PRIORITIES: PriorityItem[] = [
  prio("pr-will", "Will is 5 years stale", "Critical continuity gap — company stake & new heir not reflected.", "kya", "Review now", "risk"),
  prio("pr-fd", "FD maturing — no instruction", "₹18.5L FD will auto-close to savings in 23 days.", "kab", "23 days", "warn"),
  prio("pr-land", "Land title blocking actions", "Mutation pending — sale/pledge unavailable until resolved.", "karna", "90+ days", "warn"),
  prio("pr-elec", "2 bills due this week", "Electricity & broadband due; not on autopay.", "kab", "This week", "info"),
];

export const READINESS: ReadinessDimension[] = [
  dim("coverage", "Asset Coverage", 82, "Most assets are captured across all 8 domains.", ["82% of expected categories have at least one record", "Digital & memories well covered", "Business entity docs partially missing"]),
  dim("protection", "Protection", 78, "Insurance and nominees are mostly in place.", ["Life & health cover active", "12 of 15 assets have verified nominees", "3 nominations unverified"]),
  dim("continuity", "Continuity", 61, "Succession readiness is the weakest area.", ["Will is outdated (2021)", "No power of attorney for health", "Handover access confirmed for 1 of 2 households"]),
  dim("compliance", "Compliance", 88, "Tax and filings are current.", ["ITR filed & verified", "GST filings up to date", "Advance tax Q3 upcoming"]),
  dim("access", "Access & Security", 70, "Secure, but access handover is partial.", ["No raw passwords stored", "2FA on primary accounts", "Only Arjun has emergency access"]),
];

// Representative 20 of the 100 journeys, grouped as in the spec.
export const JOURNEYS: Journey[] = [
  jrn("j1", "Money Matters", "Grow idle savings", "A large balance is sitting idle in savings", ["bank-accounts", "mutual-funds"], ["Owner", "Advisor"], ["Review idle balances", "Compare instruments", "Reinvest with nominee"]),
  jrn("j2", "Money Matters", "Handle a maturing FD", "A fixed deposit is maturing soon", ["fixed-deposits"], ["Owner", "Banker"], ["See maturity & rate", "Decide renew/reinvest", "Confirm nominee"]),
  jrn("j3", "Money Matters", "Make an insurance claim", "A medical or life event occurs", ["health-insurance", "life-insurance"], ["Owner", "Spouse", "TPA"], ["Gather documents", "Notify insurer", "Track settlement"]),
  jrn("j4", "Homes & Property", "Sell a property", "The family decides to sell a home", ["residential", "legal"], ["Owner", "Lawyer", "Broker"], ["Confirm title", "Value & list", "Execute transfer"]),
  jrn("j5", "Homes & Property", "Rent out a flat", "A property becomes vacant", ["residential"], ["Owner", "Lawyer"], ["Set terms", "Verify tenant", "Register agreement"]),
  jrn("j6", "Homes & Property", "Resolve a title issue", "A title/mutation entry is pending", ["land", "legal"], ["Owner", "Advocate"], ["Identify gap", "Engage advocate", "File correction"]),
  jrn("j7", "Tax & Compliance", "File income tax return", "Filing season arrives", ["itr", "advisors"], ["Owner", "CA"], ["Collect proofs", "Compute", "File & verify"]),
  jrn("j8", "Tax & Compliance", "Pay advance tax", "A quarterly instalment is due", ["advance-tax"], ["Owner", "CA"], ["Estimate income", "Compute instalment", "Pay challan"]),
  jrn("j9", "Health & Care", "Manage a chronic condition", "A member needs ongoing care", ["medical-records", "directives"], ["Member", "Doctor", "Caregiver"], ["Consolidate records", "Set reminders", "Share with caregiver"]),
  jrn("j10", "Health & Care", "Prepare a care directive", "A member wants to record wishes", ["directives", "legal"], ["Member", "Lawyer"], ["Record wishes", "Name proxy", "Store & share"]),
  jrn("j11", "Children & Dependents", "Plan for a child's education", "A child nears a major milestone", ["mutual-funds", "bank-accounts"], ["Parent", "Advisor"], ["Project costs", "Earmark funds", "Automate SIP"]),
  jrn("j12", "Children & Dependents", "Update guardianship", "A dependent's situation changes", ["legal", "family"], ["Parent", "Lawyer"], ["Review guardian", "Update will", "Communicate"]),
  jrn("j13", "Legacy & Continuity", "Create or update a will", "Assets or heirs have changed", ["will", "nominations"], ["Owner", "Lawyer"], ["Map assets", "Draft/update", "Register"]),
  jrn("j14", "Legacy & Continuity", "Set up emergency access", "The family wants a continuity plan", ["digital-accounts", "legal"], ["Owner", "Trusted member"], ["Choose trustee", "Define scope", "Store securely"]),
  jrn("j15", "Business & Ownership", "Plan business succession", "An owner plans an exit or handover", ["company", "legal"], ["Owner", "CA", "Lawyer"], ["Map stake & roles", "Draft plan", "Update will"]),
  jrn("j16", "Business & Ownership", "Review directorships", "Compliance review is due", ["company", "partnerships"], ["Director", "CA"], ["List entities", "Check ROC", "Fix gaps"]),
  jrn("j17", "Digital Life", "Secure digital accounts", "The family audits online access", ["digital-accounts", "subscriptions"], ["Owner"], ["List accounts", "Set recovery & 2FA", "Nominate heir"]),
  jrn("j18", "Everyday Life", "Automate recurring bills", "Bills are paid manually", ["subscriptions", "loans"], ["Owner"], ["List recurring", "Set autopay", "Add reminders"]),
  jrn("j19", "Multi-Household", "Coordinate two households", "The family spans two cities", ["family", "service"], ["Family", "Service providers"], ["Map households", "Assign owners", "Share safely"]),
  jrn("j20", "Multi-Household", "Rehearse a continuity event", "The family tests its readiness", ["legal", "digital-accounts"], ["Family", "Trustee"], ["Simulate access", "Spot gaps", "Fix & re-test"]),
];

export const JOURNEY_GROUPS = Array.from(new Set(JOURNEYS.map((j) => j.group)));

// ---------- tiny factory helpers (keep data terse) ----------
function cat(id: string, domain: Category["domain"], name: string, purpose: string, typicalDocs: string[], keyFields: string[], typicalOwner: string, recordCount: number): Category {
  return { id, domain, name, purpose, typicalDocs, keyFields, typicalOwner, recordCount };
}
function person(id: string, name: string, role: Person["role"], relation: string, trusted: boolean, access: Person["access"], avatarColor: string, skills: string[], phone?: string): Person {
  return { id, name, role, relation, trusted, access, avatarColor, skills, phone };
}
function rec(id: string, categoryId: string, title: string, subtitle: string, status: FamilyRecord["status"], value: string, owner: string, updated: string, tags: string[], relations: FamilyRecord["relations"], possibleActions: string[]): FamilyRecord {
  return { id, categoryId, title, subtitle, status, value, owner, updated, tags, relations, possibleActions };
}
function rel(type: FamilyRecord["relations"][number]["type"], targetId: string, targetLabel: string) {
  return { type, targetId, targetLabel };
}
function action(id: string, name: string, verb: string, description: string, appliesTo: ActionTemplate["appliesTo"], steps: string[], neededRoles: ActionTemplate["neededRoles"]): ActionTemplate {
  return { id, name, layer: "karna", verb, description, appliesTo, steps, neededRoles };
}
function trig(id: string, kind: TriggerItem["kind"], title: string, detail: string, when: string, urgency: TriggerItem["urgency"], linkedRecordId?: string): TriggerItem {
  return { id, kind, title, detail, when, layer: "kab", urgency, linkedRecordId };
}
function bill(id: string, name: string, category: string, amount: string, due: string, status: Bill["status"], autopay: boolean): Bill {
  return { id, name, category, amount, due, status, autopay };
}
function dec(id: string, title: string, context: string, options: string[], waitingOn: string, layer: Decision["layer"]): Decision {
  return { id, title, context, options, waitingOn, layer };
}
function prio(id: string, title: string, detail: string, layer: PriorityItem["layer"], due: string, severity: PriorityItem["severity"]): PriorityItem {
  return { id, title, detail, layer, due, severity };
}
function dim(id: string, name: string, score: number, summary: string, drivers: string[]): ReadinessDimension {
  return { id, name, score, summary, drivers };
}
function jrn(id: string, group: string, title: string, trigger: string, categories: string[], roles: string[], steps: string[]): Journey {
  return { id, group, title, trigger, categories, roles, steps };
}
