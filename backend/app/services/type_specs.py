"""Per-type record forms (ADR-014, category schema v2), from the product
team's "Category & type field design" sheet, reviewed 2026-11-17.

Field strings: "Key|Label|kind|options"  (Label, kind, options optional).
  Key   = the stored field name (part of the encryption context). Existing
          names are reused where the meaning matches.
  kind  = text (default), date, amount, number, select, masked, person,
          long, link:<category ids comma-separated>
  options = "a/b/c" for select.
A type: T(label, aliases, e=[...], h=[...], a=[...], docs=(e, h, a), via="")
  via = sheet fields covered by the form itself (record name, Whose is it?,
        the type picker, attachments).
"""

from __future__ import annotations

import re


def T(label, aliases=(), e=(), h=(), a=(), docs=("", "", ""), via="", hidden=False):
    return dict(label=label, aliases=list(aliases), essential=list(e), helpful=list(h),
                additional=list(a), docs=dict(zip(("essential", "helpful", "additional"), docs)),
                via=via, hidden=hidden)

SPECS = {
# ---------------------------------------------------------------- Property
"property": dict(types=[
  T("Flat / Apartment", ["Apartment"],
    e=["Address / location|Address / flat no."],
    h=["Society name", "Share certificate number", "Linked loan||link:loans",
       "Maintenance due||amount", "Property issues|||"],
    a=["Area and unit|Carpet area", "Floor", "Parking", "Possession date||date",
       "Property card / CTS number"],
    docs=("Registered agreement / sale deed",
          "Share certificate (if society); Index II (MH); tax receipt",
          "OC; approved plan; parking allotment"),
    via="Property name → record name · Owner → Whose is it?"),
  T("House / Bungalow / Villa", ["House", "Villa / bungalow"],
    e=["Address / location|Address"],
    h=["Survey / plot number|Land identifier", "Property tax number", "Linked loan||link:loans",
       "Caretaker||person"],
    a=["Area and unit|Plot area", "Constructed area", "Building approval", "Repairs||long"],
    docs=("Sale / title deed", "Property card / 7/12 as applicable; tax receipt",
          "Sanctioned plan; OC; survey map"),
    via="Property name → record name · Owner → Whose is it?"),
  T("Residential / NA Plot", ["Plot"],
    e=["Address / location|Location", "Survey / plot number|Plot / survey number"],
    h=["Area and unit|Land area", "Property use|Land-use status", "Linked loan||link:loans"],
    a=["Dimensions", "Frontage", "Zoning", "Survey details||long"],
    docs=("Title / sale deed", "Property card / 7/12 as applicable; layout or NA order",
          "Survey / demarcation map; mutation records"),
    via="Property name → record name · Owner → Whose is it?"),
  T("Agricultural Land / Farm", ["Farm land", "Land"],
    e=["Address / location|Village / location", "Survey / plot number|Survey / Gat number"],
    h=["Area and unit|Land area", "Property use|Crop / usage", "Access", "Managed by||person"],
    a=["Irrigation", "Cultivation", "Tenancy", "Farm house details||long"],
    docs=("7/12 or local record of rights; title deed",
          "8A; Ferfar / mutation record; survey map",
          "Crop records; water rights; revenue receipts"),
    via="Farm name → record name · Owner → Whose is it?"),
  T("Commercial Property", ["Factory", "Office", "Shop", "Warehouse"],
    e=["Address / location|Address", "Unit type||select|Shop/Office/Showroom/Warehouse/Factory/Other"],
    h=["Tenant", "Expected monthly rent|Rent amount|amount", "Property tax number"],
    a=["Area and unit|Area", "Property use|Permitted use", "Maintenance", "Licensing"],
    docs=("Title deed or lease", "Lease / licence; tax receipt; occupancy proof",
          "OC; approved plan; use approvals"),
    via="Property name → record name · Owner → Whose is it?"),
  T("Other Property", [],
    e=["Address / location", "Description||long"],
    h=["Estimated value|Asset value|amount", "Property agent contacts|Associated contact",
       "Property issues|Concerns"],
    a=["Custom identifiers", "Property use|Usage", "Restrictions"],
    docs=("Ownership / right document", "Applicable land record or allotment",
          "Other supporting documents"),
    via="Property name → record name · Owner → Whose is it?"),
]),
# ---------------------------------------------------------------- Bank
"bank": dict(types=[
  T("Savings / Salary", ["Savings account", "Joint account"],
    e=["Bank name", "Masked account number|Account number|masked"],
    h=["IFSC", "Approximate balance||amount", "Nominee||person", "Linked EMI / SIP"],
    a=["Branch", "Registered mobile reference", "Interest rate", "Last activity||date"],
    docs=("Passbook / statement / bank confirmation", "Nomination acknowledgement",
          "Account-opening evidence"),
    via="Account nickname → record name · Holder → Whose is it?"),
  T("Current / Business", ["Current account"],
    e=["Bank name|Bank", "Masked account number|Account number|masked"],
    h=["Authorised operator||person", "Branch", "Approximate balance||amount", "Business name"],
    a=["IFSC", "Fees", "Cash facilities"],
    docs=("Statement / bank confirmation", "Bank mandate / signatory authority",
          "Resolution / registration documents"),
    via="Account nickname → record name · Holder / entity → Whose is it?"),
  T("NRE / NRO / Overseas", ["NRE / NRO account"],
    e=["Bank name|Bank", "Masked account number|Account identifier|masked", "Country / currency"],
    h=["Account classification||select|NRE/NRO/RFC/FCNR/Other", "Resident country",
       "Nominee||person", "Bank representative phone|Contact"],
    a=["SWIFT / IBAN", "Tax / repatriation instructions||long"],
    docs=("Statement / deposit confirmation", "Nomination / residency documents",
          "Supporting declarations"),
    via="Account nickname → record name · Holder → Whose is it?"),
  T("Other / Special", [],
    e=["Bank name|Institution", "Masked account number|Identifier|masked"],
    h=["Use of money|Purpose", "Approximate balance||amount", "Restriction / access contact"],
    a=["Special regulations||long", "Authorised operator||person"],
    docs=("Statement / account confirmation", "Mandate / account terms", "Supporting records"),
    via="Account nickname → record name · Holder → Whose is it?"),
]),
# ---------------------------------------------------------------- Bank deposits
"savings": dict(name="Bank deposits", types=[
  T("Fixed Deposit (FD)", ["Fixed deposit"],
    e=["Institution|Bank / provider", "Deposit reference|Receipt or account no.|masked",
       "Principal amount|Principal|amount"],
    h=["Maturity date||date", "Interest rate", "Nominee||person", "Renewal reminder||date"],
    a=["Payout option||select|Cumulative/Payout/Tax-saving/NRE", "Linked account||link:bank",
       "Lien"],
    docs=("FD receipt / deposit advice", "Nomination confirmation", "Interest / TDS statement"),
    via="FD name → record name · Owner → Whose is it?"),
  T("Recurring Deposit (RD)", ["Recurring deposit"],
    e=["Institution|Bank", "Deposit reference|Account no.", "Monthly instalment||amount"],
    h=["Maturity date||date", "Linked account|Linked savings account|link:bank",
       "Instalment reminder||date"],
    a=["Interest rate", "Outstanding instalments||number", "Maturity estimate||amount",
       "Account classification||select|NRE/NRO/Resident"],
    docs=("RD advice / passbook", "Deposit statement", "Maturity advice"),
    via="RD name → record name · Owner → Whose is it?"),
  T("Other deposit", ["Small savings", "Cash"], hidden=True,
    e=["Institution", "Deposit reference", "Principal amount||amount"],
    h=["Interest rate", "Maturity date||date", "Nominee||person"],
    docs=("Deposit receipt", "", ""),
    via="Only for records made before ADR-014; not offered for new records"),
]),
# ---------------------------------------------------------------- Investments
"investments": dict(types=[
  T("Mutual Fund", ["Mutual funds"],
    e=["Institution / platform|AMC", "Folio / account reference|Folio no."],
    h=["Invested amount||amount", "SIP amount||amount", "Nominee||person", "Advisor||person"],
    a=["Fund type||select|Equity/Debt/Hybrid/ELSS/Index/International/Fund of funds/Other",
       "Units / NAV", "Plan||select|Direct/Regular", "Transaction history||long"],
    docs=("CAS / fund statement", "Nomination confirmation", "Capital gains statement"),
    via="Investment name / scheme → record name · Owner → Whose is it?"),
  T("Shares / Demat / ETF", ["Shares", "ETF"],
    e=["Institution / platform|Broker / DP", "Folio / account reference|Demat / BO account"],
    h=["Holdings summary||long", "Nominee||person", "Company phone|Broker contact"],
    a=["ISIN / share quantities||long", "Trade history||long"],
    docs=("Demat holding statement", "Nomination confirmation", "Contract notes"),
    via="Account nickname → record name · Owner → Whose is it?"),
  T("Bonds / Government Securities", ["Bonds"],
    e=["Institution / platform|Issuer", "Folio / account reference|Holding reference"],
    h=["Invested amount|Investment amount|amount", "Maturity date||date", "Coupon contact"],
    a=["ISIN", "Coupon rate", "Quantity||number", "Acquisition price||amount"],
    docs=("Certificate / holding statement", "Interest / redemption statement",
          "Transaction confirmations"),
    via="Security / bond name → record name · Owner → Whose is it?"),
  T("Government Savings / Provident Fund", ["Retirement funds"],
    e=["Scheme||select|PPF/EPF/VPF/NPS/APY/NSC/KVP/SSY/SCSS/Other",
       "Institution / platform|Institution / employer",
       "Folio / account reference|Account / UAN / PRAN"],
    h=["Current value||amount", "Maturity date|Maturity / withdrawal date|date",
       "Nominee||person"],
    a=["Contribution frequency||select|Monthly/Quarterly/Yearly/One-time",
       "Tax and exit details||long"],
    docs=("Passbook / certificate / account statement", "Nomination record",
          "Annual statements"),
    via="Scheme name → record name · Owner → Whose is it?"),
  T("Startup & Other Investments", ["AIF / PMS", "Unlisted shares"],
    e=["Instrument type||select|Equity shares/SAFE/Convertible note/CCD/Fund units/Other",
       "Invested amount|Amount invested|amount"],
    h=["Company phone|Company contact", "Holding percentage|% holding", "Liquidity / exit date||date"],
    a=["Current value|Valuation|amount", "Vesting", "Commitments", "Rights||long"],
    docs=("Share certificate / agreement / investment confirmation",
          "Shareholding statement / cap table extract", "Subscription / shareholder agreements"),
    via="Company / fund name → record name · Owner → Whose is it?"),
  T("Other Investment", [],
    e=["Institution / platform|Provider", "Folio / account reference|Reference"],
    h=["Current value|Approximate value|amount", "Maturity date|Due or maturity date|date",
       "Company phone|Contact"],
    a=["Product details||long"],
    docs=("Certificate / statement", "Any supporting confirmation", "Optional records"),
    via="Investment name → record name · Owner → Whose is it?"),
]),
# ---------------------------------------------------------------- Insurance
"insurance": dict(types=[
  T("Life Insurance", ["Life"],
    e=["Insurer", "Policy reference|Policy number", "Insured person|Life assured|person",
       "Sum insured|Cover amount|amount"],
    h=["Nominee||person", "Renewal date|Premium due date|date",
       "Agent / manager contact|Agent / claim contact", "Expiry date||date"],
    a=["Policy type||select|Term/Savings-linked/ULIP/Other", "Premium term", "Riders",
       "Surrender details||long"],
    docs=("Policy schedule / bond", "Nomination confirmation; latest premium receipt",
          "Benefit illustration / rider schedule"),
    via="Policy nickname → record name"),
  T("Health Insurance", ["Health"],
    e=["Insurer", "Policy reference|Policy number",
       "Family members / pets covered|Covered family members", "Sum insured|Cover amount|amount"],
    h=["Renewal date||date", "TPA / claim contact", "Network hospital link"],
    a=["Plan type||select|Individual/Family floater/Employer/Senior citizen/Top-up",
       "Deductible||amount", "Co-pay", "Waiting period", "Claim history||long"],
    docs=("Policy schedule / health e-card", "Latest premium receipt", "Claim forms / approvals"),
    via="Policy nickname → record name"),
  T("Vehicle Insurance", ["Vehicle (car / bike)"],
    e=["Insurer", "Policy reference|Policy no.", "Linked vehicle||link:vehicles"],
    h=["Expiry date||date", "Coverage type||select|Comprehensive/Third-party/Own damage",
       "Agent / manager contact|Insurer contact"],
    a=["IDV||amount", "Add-ons", "No-claim bonus"],
    docs=("Policy schedule / certificate", "Last premium / renewal proof", "Claim records"),
    via="Policy nickname → record name"),
  T("Home / Property Insurance", ["Home"],
    e=["Insurer", "Policy reference|Policy no.", "Linked property||link:property",
       "Sum insured|Coverage amount|amount"],
    h=["Expiry date||date", "Insured items||long", "Agent / manager contact|Contact"],
    a=["Deductible||amount", "Exclusions||long", "Add-on cover"],
    docs=("Policy schedule", "Premium receipt", "Claim documents"),
    via="Policy nickname → record name"),
  T("Personal Accident / Critical Illness", [],
    e=["Insurer", "Policy reference|Policy no.", "Insured person||person",
       "Sum insured|Cover amount|amount"],
    h=["Expiry date||date", "Nominee|Beneficiary|person", "Agent / manager contact|Claim contact"],
    a=["Benefit conditions||long", "Waiting period", "Disability details||long"],
    docs=("Policy schedule", "Premium receipt", "Rider / benefit wording"),
    via="Policy nickname → record name"),
  T("Travel Insurance", ["Travel"],
    e=["Insurer", "Policy reference|Policy no.", "Family members / pets covered|Travellers",
       "Trip dates"],
    h=["Emergency assistance number", "Destination", "Sum insured|Coverage amount|amount"],
    a=["Baggage / cancellation cover", "Exclusions||long"],
    docs=("Policy certificate", "Travel assistance card", "Claim instructions"),
    via="Policy nickname → record name"),
  T("Pet Insurance", [],
    e=["Insurer", "Policy reference|Policy no.", "Family members / pets covered|Pets covered"],
    h=["Expiry date||date", "Agent / manager contact|Vet / claim contact",
       "Sum insured|Cover amount|amount"],
    a=["Deductible||amount", "Exclusions||long"],
    docs=("Policy schedule", "Premium receipt", "Claim records"),
    via="Policy nickname → record name"),
  T("Other Personal Insurance", ["Business"],
    e=["Insurer", "Policy reference|Policy no.", "Coverage summary|What is covered?|long"],
    h=["Renewal date||date", "Nominee|Beneficiary / contact|person"],
    a=["Product terms||long"],
    docs=("Policy certificate", "Premium receipt", "Optional documents"),
    via="Policy nickname → record name"),
]),
# ---------------------------------------------------------------- Loans
"loans": dict(types=[
  T("Home / Property Loan", ["Home loan", "Loan against property"],
    e=["Lender", "Loan reference|Loan account no.", "Linked property|Property linked|link:property"],
    h=["Monthly instalment|EMI|amount", "Next due date||date", "Outstanding amount||amount",
       "Loan insurance policy|Loan protection", "Co-borrower||person"],
    a=["Interest rate", "Tenure", "Mortgage details||long",
       "Loan purpose|Purpose|select|Purchase/Construction/Renovation/Loan against property/Plot"],
    docs=("Sanction letter / loan agreement", "Latest loan statement",
          "Repayment schedule; NOC on closure"),
    via="Loan nickname → record name · Borrower → Whose is it?"),
  T("Personal Loan", ["Personal loan"],
    e=["Lender", "Loan reference|Loan no.", "Loan amount||amount"],
    h=["Monthly instalment|EMI|amount", "Next due date||date", "Outstanding amount||amount",
       "Lender mobile number|Lender contact"],
    a=["Interest rate", "Tenure", "Guarantor||person",
       "Loan purpose|Purpose|select|Wedding/Medical/Travel/Consumer durable/Other"],
    docs=("Sanction letter / agreement", "Latest statement", "Repayment schedule; NOC"),
    via="Loan nickname → record name · Borrower → Whose is it?"),
  T("Vehicle Loan", ["Vehicle loan"],
    e=["Lender", "Loan reference|Loan no.", "Linked vehicle||link:vehicles"],
    h=["Monthly instalment|EMI|amount", "Next due date||date", "Outstanding amount||amount"],
    a=["Hypothecation", "Closure details||long"],
    docs=("Sanction / loan agreement", "Latest loan statement", "NOC; RC endorsement"),
    via="Loan nickname → record name · Borrower → Whose is it?"),
  T("Education Loan", ["Education loan"],
    e=["Lender", "Loan reference|Loan no.", "Student||person"],
    h=["College / course", "Co-borrower||person", "EMI start / moratorium||date"],
    a=["Loan amount|Amount|amount", "Interest rate", "Collateral"],
    docs=("Sanction letter / agreement", "Repayment schedule", "Admission / fee letter"),
    via="Loan nickname → record name · Borrower → Whose is it?"),
  T("Gold / Asset-backed Loan", ["Gold loan"],
    e=["Lender", "Loan reference|Account no.",
       "Pledged asset||link:jewellery,savings,investments,insurance,property"],
    h=["Outstanding amount|Amount outstanding|amount", "Next due date|Due date|date",
       "Custodian contact"],
    a=["Interest rate", "Purity / security detail"],
    docs=("Sanction / pledge receipt", "Collateral acknowledgement",
          "Redemption / release documents"),
    via="Loan nickname → record name · Borrower → Whose is it?"),
  T("Business Loan", ["Business loan"],
    e=["Lender", "Loan reference|Account no.", "Business name"],
    h=["Monthly instalment|EMI or repayment|amount", "Outstanding amount||amount",
       "Guarantor||person"],
    a=["Covenants||long", "Security", "Facility limits"],
    docs=("Sanction / loan agreement", "Latest loan statement", "Charge / guarantee documents"),
    via="Loan nickname → record name · Borrower → Whose is it?"),
  T("Credit Card / Overdraft", ["Credit card"],
    e=["Lender|Issuer", "Card last 4 digits|Last 4 digits|masked"],
    h=["Outstanding amount|Amount due|amount", "Next due date|Payment date|date",
       "Credit / OD limit||amount"],
    a=["Interest rate", "Repayment arrangement||long"],
    docs=("Card / facility statement", "Sanction / terms (overdraft)", "Closure records"),
    via="Card nickname → record name · Holder → Whose is it? · never CVV, PIN or OTP"),
  T("Family / Other Loan", [],
    e=["Lender|Lent by (person / institution)", "Loan amount|Amount|amount"],
    h=["Repayment plan||long", "Outstanding amount||amount", "Lender mobile number|Contact"],
    a=["Interest rate", "Guarantor||person"],
    docs=("Loan agreement or transfer proof", "Repayment receipts", "Settlement evidence"),
    via="Loan nickname → record name · Borrower → Whose is it?"),
]),
# ---------------------------------------------------------------- Vehicles
"vehicles": dict(types=[
  T("Car / Two-wheeler / EV", ["Car", "Two-wheeler", "Electric vehicle"],
    e=["Registration reference|Registration no.",
       "Vehicle type||select|Car/Two-wheeler/Electric car/Electric two-wheeler"],
    h=["Vehicle insurance number|Insurance", "PUC / fitness expiry||date",
       "Linked loan||link:loans", "Preferred mechanic / service centre|Service contact"],
    a=["Make and model|Model", "Chassis number||masked", "Warranty", "Service due|Service schedule|date"],
    docs=("Registration certificate (RC)", "Insurance policy",
          "Invoice; warranty; service records"),
    via="Vehicle name → record name · Owner → Whose is it?"),
  T("Other Vehicle", ["Commercial vehicle"],
    e=["Registration reference|Identifier / registration",
       "Vehicle type||select|Commercial/Tractor/Boat/Other"],
    h=["Vehicle insurance number|Insurance", "Key contact", "Linked loan||link:loans"],
    a=["Capacity", "Permits", "Service details||long"],
    docs=("Ownership / registration document", "Relevant certificates", "Receipts"),
    via="Vehicle name → record name · Owner → Whose is it?"),
]),
# ---------------------------------------------------------------- Valuables & cash
"jewellery": dict(name="Valuables & cash", types=[
  T("Jewellery / Gold / Silver / Precious Stone", ["Gold", "Silver", "Diamonds", "Jewellery"],
    e=["Metal / type||select|Gold/Silver/Platinum/Diamond/Precious stone/Other",
       "Storage location|Stored where"],
    h=["Weight / quantity|Weight", "Purity / certification|Purity",
       "Estimated value|Approx value|amount", "Access person||person"],
    a=["Carats", "Stone grading", "Serial / HUID"],
    docs=("Photo; invoice if available", "Valuation or hallmark certificate", "Detailed appraisal"),
    via="Item name → record name · Owner → Whose is it?"),
  T("Cash at home", [],
    e=["Estimated value|Amount|amount", "Storage location|Kept where"],
    h=["Access person||person", "Last counted||date"],
    a=["Description|Notes|long"],
    docs=("Photo (optional)", "", ""),
    via="Name → record name · Owner → Whose is it? (new type, not in the sheet)"),
]),
# ---------------------------------------------------------------- Collectibles
"collectibles": dict(types=[
  T("Art / Antique / Collectible", ["Art", "Antiques", "Watches", "Collectibles"],
    e=["Description||long", "Storage location"],
    h=["Estimated value|Value|amount", "Expert / contact", "Linked insurance|Insurance|link:insurance"],
    a=["Creator / maker|Artist", "Edition", "Provenance||long"],
    docs=("Photo / ownership proof", "Authenticity certificate", "Appraisal"),
    via="Item name → record name · Owner → Whose is it?"),
]),
# ---------------------------------------------------------------- People
"relatives": dict(types=[
  T(t, [t] if t != "Relative" else [],
    e=["Relationship", "Phone|Contact number"],
    h=["Address", "Birthday||date", "Emergency role"],
    a=["Family tree links", "Email|Other contact methods"],
    docs=("Photo (optional)", "Optional important documents", "Optional documents"),
    via="Name → record name")
  for t in ["Parents", "Siblings", "Extended family", "In-laws"]
]),
"friends": dict(types=[
  T(t, [t],
    e=["Relationship|Relationship / how known", "Phone|Contact"],
    h=["Location|City", "Expertise / support|Expertise", "Family connection"],
    a=["Important dates"],
    docs=("No documents needed", "Optional notes", "Optional documents"),
    via="Name → record name")
  for t in ["Close friend", "Colleague", "Mentor", "Community contact"]
]),
"contacts": dict(types=[
  T("Emergency contact", ["Emergency contact"],
    e=["Phone|Contact number", "When to contact|Reason to call"],
    h=["Availability", "Backup contact"],
    a=["Address", "Special instructions||long"],
    docs=("No documents needed", "Optional notes", "Optional documents"),
    via="Name → record name (3 fields at first, as the sheet asks)"),
] + [
  T(t, [t],
    e=["Relationship / role", "Phone"],
    h=["Email", "When to contact", "Backup contact"],
    a=["Location", "Address", "Help they can give"],
    docs=("No documents needed", "", ""),
    via="Name → record name (not in the sheet: split by me)")
  for t in ["Family coordinator", "Institution contact", "Neighbour"]
]),
"providers": dict(types=[
  T(t, [t],
    e=["Phone"],
    h=["Professional / firm name|Company", "Address", "Service due date||date",
       "Trusted by||person"],
    a=["Fees", "Contract dates", "Service history||long"],
    docs=("Business card (optional)", "Service agreement or invoice", "Service reports"),
    via="Name → record name · Service / profession → the type picker")
  for t in ["CA", "Lawyer", "Family office", "Estate agent", "Insurance adviser",
            "Home services", "Doctor", "Other service"]
]),
# ---------------------------------------------------------------- Legal
"legal": dict(types=[
  T(t, [t],
    e=[],
    h=["Valid until|Expiry date|date", "Adviser / custodian|Legal contact", "Original location"],
    a=["Issuing authority", "Reference number", "Case / status"],
    docs=("Upload the document", "Supporting record", "Historic versions"),
    via="Document nickname → record name · Document type → the type picker · Holder → Whose is it?")
  for t in ["Property documents", "Agreement", "Authority / mandate", "Certificate",
            "Registration", "Tax record", "Identity document", "Other document"]
]),
"wills": dict(types=[
  T(t, [t],
    e=["Person / family concerned"],
    h=["Original location", "Executor / coordinator|Executor / lawyer", "Next action"],
    a=["Document reference|Registration / filing details", "Timelines||long"],
    docs=("Will / deed / relevant evidence", "Supporting documents", "Orders / correspondence"),
    via="Document name → record name · Document type → the type picker")
  for t in ["Will", "Trust", "Nomination", "Legal heir", "Handover instructions"]
]),
# ---------------------------------------------------------------- Medical
"health": dict(types=[
  T(t, [t],
    e=["Doctor|Doctor / hospital"],
    h=["Record date|Date|date", "Condition summary||long", "Next appointment|Follow-up|date",
       "Hospital / clinic"],
    a=["Tests||long", "Treatment details||long", "Care instructions||long", "Record location"],
    docs=("Prescription, report or discharge summary", "Medicine / test documents",
          "Clinical attachments"),
    via="Family member → Whose is it? · Record type → the type picker")
  for t in ["Prescription", "Test report", "Discharge summary", "Care plan", "Appointment"]
]),
"pets": dict(types=[
  T(t, [t],
    e=["Caretaker||person"],
    h=["Veterinarian|Vet", "Next vaccination|Vaccination due|date",
       "Care instructions|Feeding / care instructions|long"],
    a=["Microchip number", "Allergy / medical details||long"],
    docs=("Photo (optional)", "Vaccination record", "Pet insurance"),
    via="Pet name → record name · Animal type → the type picker")
  for t in ["Dog", "Cat", "Bird", "Other pet"]
]),
"career": dict(types=[
  T(t, [t],
    e=["Employer", "Role"],
    h=["HR contact", "Salary / benefits reference", "Leaving date|Last working day|date"],
    a=["UAN / PF number|PF / ESIC", "Promotions||long", "Exit details||long"],
    docs=("Offer / appointment letter", "Payslip / relieving letter", "Tax and appraisal records"),
    via="Family member → Whose is it?")
  for t in ["Current job", "Past job", "PF / gratuity", "Pension", "Freelance / consulting"]
]),
"companies": dict(types=[
  T(t, [t],
    e=["Entity name|Business / company name", "Document type"],
    h=["Expiry date||date", "CA / lawyer contact", "Action due||date"],
    a=["Registration reference|Reference number", "Renewal details"],
    docs=("Relevant registration / document", "Supporting filing", "Older versions"),
    via="Document name → record name · Owner → Whose is it?")
  for t in ["Company", "Partnership / LLP", "Family business", "Sole proprietorship"]
]),
"digital": dict(types=[
  T(t, [t],
    e=["Service / device|Platform", "Account identifier|Account identifier (username or email)"],
    h=["Recovery contact", "Family access instructions|Secure access instructions|long",
       "Renewal date||date"],
    a=["Domain expiry||date", "Licence terms", "Wallet public address"],
    docs=("Purchase / licence proof", "Agreement / subscription invoice", "Ownership proof"),
    via="Asset name → record name · Account owner → Whose is it? · never passwords, seed phrases, recovery codes or private keys")
  for t in ["Email", "Online account", "Device", "Digital subscription", "Domain / website"]
]),
"memories": dict(types=[
  T(t, [t],
    e=["People in it|People / family"],
    h=["Date / occasion|Date", "Location", "Story||long"],
    a=["Tags", "Album"],
    docs=("Photo / video", "Optional documents", "Optional originals"),
    via="Title / occasion → record name · Media upload → attachments")
  for t in ["Photo album", "Video", "Letter", "Family story", "Milestone"]
]),
}

# Categories the sheet doesn't cover: today's fields, split into tiers by me.
# (category, essential, helpful, additional, essential document prompt)
UNCOVERED = {
  "crypto": (["Platform / wallet label", "Asset name"],
             ["Holding quantity", "Estimated value", "Recovery instruction location"],
             ["Review date"], "Exchange statement or wallet public address (never the seed phrase)"),
  "evidence": (["Case / notice reference", "Authority / court"],
               ["Next date", "Lawyer name", "Matter summary"],
               ["Evidence location", "Parties involved", "Date of evidence"],
               "Notice, order or case filing"),
  "caution": (["Concern summary", "Relevant person / organisation"],
              ["Suggested precautions", "Date recorded"],
              ["Evidence reference", "Review date", "Phone", "Occupation", "Address", "Location"],
              "Evidence (optional)"),
  "history": (["Condition / procedure", "Current status"],
              ["Date / period", "Treating doctor", "Special instructions"],
              ["Supporting record location"], "Discharge summary or report"),
  "emergency": (["Situation", "First action", "Primary contact"],
                ["Backup contact", "Important location"], ["Last reviewed"],
                "Emergency card or plan (optional)"),
  "secrets": (["Instruction summary", "Intended recipient"],
              ["When it applies", "Reference location"],
              ["Review date", "Secret category", "Description", "People involved",
               "Impact on family", "Emotion tied to it", "Confidentiality level",
               "Date of relevance", "Notes for disclosure"], "None needed"),
  "recipes": (["Contributor", "Ingredients"],
              ["Cooking instructions", "Date / occasion", "Family significance"],
              ["Story / instructions", "Media location", "Who should inherit this", "Notes"],
              "Photo or voice note (optional)"),
  "tax": (["Assessment year", "Acknowledgement number"],
          ["Filed on", "Tax paid / refund amount", "CA / filed by"],
          ["PAN (masked)", "Next due date"], "ITR-V / acknowledgement"),
  "ids": (["Document number (masked)", "Name as on document"],
          ["Expiry date", "Where the original is kept"],
          ["Issued by", "Issue date", "Whose ID"], "Scan of the ID (front and back)"),
  "vault": (["Issued by", "Where the original is kept"],
            ["Document date", "Expiry date"], ["Document name", "Notes"], "The document"),
  "education": (["Student", "Institution", "Class / course"],
                ["Annual fees", "Fee due date", "Contact person"],
                ["Roll / enrolment number"], "Admission letter or fee receipt"),
  "utilities": (["Provider", "Consumer number"],
                ["Amount", "Due date", "Auto-pay"],
                ["Connection address", "Paid from account", "Consumer name"], "Latest bill"),
  "traditions": (["When it happens", "Who leads it"],
                 ["How it is done", "Things needed"],
                 ["Story behind it", "Name"], "Photo or voice note (optional)"),
}

# ---------------------------------------------------------------------------
# What GET /categories serves
# ---------------------------------------------------------------------------

SCHEMA_VERSION = 2
KINDS = {"text", "date", "amount", "number", "select", "masked", "person", "long", "link"}
TIERS = ("essential", "helpful", "additional")

# Field names that must never exist: these secrets don't belong in a record.
FORBIDDEN_FIELD = re.compile(
    r"\b(cvv|cvc|pin|otp|password|passcode|seed phrase|recovery code|private key|mpin)\b",
    re.IGNORECASE,
)


def parse_field(s: str) -> dict:
    """ "Key|Label|kind|options" -> a field. "text" lets the app pick the
    input from the name (dates, amounts, phone numbers, lookups)."""
    key, label, kind, opts = (s.split("|") + ["", "", ""])[:4]
    key, label, kind = key.strip(), label.strip(), kind.strip() or "text"
    link_to: list[str] = []
    if kind.startswith("link:"):
        link_to = [c for c in kind[5:].split(",") if c]
        kind = "link"
    return {
        "key": key,
        "label": label or key,
        "kind": kind,
        "options": [o for o in opts.split("/") if o] if opts else [],
        "link_to": link_to,
    }


def _slug(label: str) -> str:
    return re.sub(r"[^a-z0-9]+", "-", label.lower()).strip("-")


def _type(t: dict) -> dict:
    return {
        "id": _slug(t["label"]),
        "label": t["label"],
        "aliases": t["aliases"],
        "hidden": t["hidden"],
        "tiers": {tier: [parse_field(s) for s in t[tier]] for tier in TIERS},
        "documents": {tier: t["docs"].get(tier, "") for tier in TIERS},
    }


def type_specs_for(category: dict) -> list[dict]:
    """The category's record types with their three tiers of fields."""
    cid = category["id"]
    if cid in SPECS:
        return [_type(t) for t in SPECS[cid]["types"]]
    e, h, a, doc = UNCOVERED[cid]
    return [
        _type(T(name, [name], e=e, h=h, a=a, docs=(doc, "", "")))
        for name in category["types"]
    ]


def display_name(category: dict) -> str:
    """ADR-014 renames: Savings & deposits -> Bank deposits, Jewellery ->
    Valuables & cash."""
    return SPECS.get(category["id"], {}).get("name") or category["name"]
