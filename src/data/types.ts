// Core domain types for the Tijori Family OS mockup.
// Modeled directly on the four-layer concept from the product spec:
//   Kya Hai (What)  · Karna Hai (Do)  · Kaun Karega (Who)  · Kab (When)

export type Layer = "kya" | "karna" | "kaun" | "kab";

export type DomainId =
  | "money"
  | "property"
  | "tax"
  | "business"
  | "legal"
  | "people"
  | "health"
  | "digital";

export interface Domain {
  id: DomainId;
  name: string;
  blurb: string;
  icon: string; // lucide icon name
  accent: string; // tailwind text color class
  tint: string; // tailwind bg tint class
}

export interface Category {
  id: string;
  domain: DomainId;
  name: string;
  purpose: string;
  typicalDocs: string[];
  keyFields: string[];
  typicalOwner: string;
  recordCount: number;
}

export type RecordStatus = "healthy" | "attention" | "risk";

export interface FamilyRecord {
  id: string;
  categoryId: string;
  title: string;
  subtitle: string;
  status: RecordStatus;
  value?: string; // display-friendly value / amount
  owner: string; // person id
  updated: string; // ISO-ish date string
  tags: string[];
  relations: Relation[];
  // flags for the Karna Hai possibility engine
  possibleActions: string[]; // action template ids
}

export type RelationType =
  | "OWNS"
  | "INSURED_BY"
  | "FINANCED_BY"
  | "ADVISED_BY"
  | "DEPENDS_ON"
  | "NOMINEE_OF"
  | "HELD_AT";

export interface Relation {
  type: RelationType;
  targetId: string; // record id or person id
  targetLabel: string;
}

export type PersonRole =
  | "owner"
  | "spouse"
  | "child"
  | "parent"
  | "advisor"
  | "professional"
  | "service";

export interface Person {
  id: string;
  name: string;
  role: PersonRole;
  relation: string; // human label e.g. "Daughter", "Chartered Accountant"
  trusted: boolean;
  access: "full" | "limited" | "view" | "none";
  avatarColor: string;
  skills: string[]; // which actions this person can help execute
  phone?: string;
}

export interface ActionTemplate {
  id: string;
  name: string;
  layer: "karna";
  verb: string; // Sell / Rent / Claim / Renew / Pledge...
  description: string;
  appliesTo: DomainId[];
  steps: string[];
  neededRoles: PersonRole[];
}

export type TriggerKind = "date" | "condition" | "life-event" | "continuity";

export interface TriggerItem {
  id: string;
  kind: TriggerKind;
  title: string;
  detail: string;
  when: string; // display date / condition
  layer: "kab";
  urgency: "soon" | "upcoming" | "future";
  linkedRecordId?: string;
}

export interface Bill {
  id: string;
  name: string;
  category: string;
  amount: string;
  due: string;
  status: "due" | "scheduled" | "paid" | "overdue";
  autopay: boolean;
}

export interface Decision {
  id: string;
  title: string;
  context: string;
  options: string[];
  waitingOn: string;
  layer: Layer;
}

export interface Journey {
  id: string;
  group: string;
  title: string;
  trigger: string;
  categories: string[];
  roles: string[];
  steps: string[];
}

export interface ReadinessDimension {
  id: string;
  name: string;
  score: number; // 0-100
  summary: string;
  drivers: string[];
}

export interface PriorityItem {
  id: string;
  title: string;
  detail: string;
  layer: Layer;
  due: string;
  severity: "risk" | "warn" | "info";
}
