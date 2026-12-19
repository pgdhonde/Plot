// On/off switches for features that are turned off for now but kept in the
// code, so they can come back with a one-line change.

/// "Confirm it's really them" (ADR-007 Part 4): comparing a code with a
/// family member, the "Not confirmed yet" status, the prompt before the
/// first share and the Readiness "family confirmed" check.
///
/// Off for now. The automatic safeguard stays on regardless: if someone's
/// security key changes, sharing with them pauses and the app warns, and
/// that warning still opens the confirm screen to clear it.
const confirmPeopleEnabled = false;

/// Plans and pricing (ADR-018 phase 1): Account → Your plan, the plans page,
/// the trial notice at signup and the upgrade sheet when a plan's limit is
/// reached. Off until Play Billing (phase 2) is ready. The server's limits
/// are switched separately (TIJORI_PLANS_ENFORCED). Off unless a build
/// turns it on with --dart-define=TIJORI_PRICING=true (the staging test
/// build), so release builds stay as they are.
const pricingEnabled = bool.fromEnvironment('TIJORI_PRICING');

/// Partners (ADR-017 slice 1): More → Partners, where partner firms' requests
/// to connect and the documents they send are approved or rejected. Off
/// until ADR-017 is reviewed and the privacy policy mentions partners. Off
/// unless a build turns it on with --dart-define=TIJORI_PARTNERS=true (the
/// staging test build for the partner team), so release builds stay as they
/// are.
const partnerPortalEnabled = bool.fromEnvironment('TIJORI_PARTNERS');

/// Files encrypted in 1 MiB chunks, up to 200 MB (ADR-023), for new files
/// on records in [streamFileCategories]. Off unless a build turns it on with
/// --dart-define=TIJORI_STREAM_FILES=true (the staging test build). Stream
/// files already stored open either way. The server has its own switch
/// (TIJORI_STREAM_FILES); if it refuses, small files go up whole as before.
const streamFilesEnabled = bool.fromEnvironment('TIJORI_STREAM_FILES');

/// The trial: bank account records only.
const streamFileCategories = {'bank'};

/// Private notes (phone, notes, fee, days) on a person's page. Off for now;
/// notes already saved stay stored, encrypted, and show again when this is
/// turned back on.
const privateNotesEnabled = false;

/// The family setup questions after "Create family" (who is in the family,
/// what they have), which build the family plan checklist. Off for now:
/// creating a family asks only for its name and goes straight to Home. The
/// questions and the plan logic stay in the code (onboarding_screen.dart).
const familySetupQuestionsEnabled = false;

/// Readiness (the % score, rings, bars and "ready" labels) anywhere in the
/// app: the add and edit forms, Kya Hai tiles, inventory cards, Home, the
/// record page and the category pages. Off for now; the scoring logic stays
/// in the code (core/readiness.dart).
const readinessEnabled = false;

/// The "Shared with you" row in the family switcher (opens the one-list
/// inbox). Off for now; the inbox screen stays and notifications about a
/// shared record still open it.
const sharedInboxEntryEnabled = false;

/// "Scan a document" and "Start a guided plan" in the "+" sheet. Off for
/// now; the scanner (smart_import_screen.dart) and guided plans stay in the
/// code, and plans already started still show on a record's page.
const scanAndPlansEnabled = false;

/// "Your Privacy Matters" before a new account's email code is sent:
/// Privacy Notice, Terms, 18+ (required) and marketing (optional). The
/// choices are recorded in the server's consent records once the account
/// exists. Signup only; sign-in is unchanged.
const signupConsentEnabled = true;

/// The Terms & Conditions box on that screen. Off until the Terms document
/// exists: agreeing to terms nobody can read isn't real consent.
const termsConsentEnabled = false;

/// The Living family map (Tijori_AutoFit_Mindmap design) in place of the
/// six-worlds family map, on Home and full screen. Off brings the old map
/// back; its code stays (family_universe_screen.dart).
const livingFamilyMapEnabled = false;

/// The "Your family / Learn about Tijori" switch on the family maps, which
/// opens the explainer mindmap. Off for now; the screen and its content
/// stay (learn_tijori_screen.dart, core/learn_tijori.dart).
const learnAboutTijoriEnabled = false;

/// The "Savings & deposits" category (shown as "Bank deposits" with the
/// typed forms) in the app's lists, pickers and maps. Off for now, with or
/// without the typed forms; the category, its logic and any records already
/// in it stay: those records still open, edit and share as before.
const savingsCategoryEnabled = false;

/// Per-type record forms (ADR-014): one page with a type picker, the type's
/// essential fields and document prompt, then "Add more details" and "More
/// details". Replaces the step-by-step Add and Edit forms. Off brings the
/// step-by-step forms back; they stay in the code (guided_form.dart).
/// Needs a server that serves `type_specs`; without them the old forms show.
const typedFormsEnabled = true;

/// "Have a tax bill or sale deed? Scan it to fill this in" at the top of the
/// Property add form. Off for now; the on-device reading stays in the code
/// (add_record_screen.dart), and documents can still be attached from the
/// form's document prompts.
const propertyScanEnabled = false;

/// "Medical history" and "Health records" shown as one category, "Medical
/// records" (the server serves both lists of types under Health records).
/// Medical history leaves the lists and pickers, and its existing records
/// show inside Medical records; they stay stored where they are, so off
/// brings the two categories back exactly as before.
const medicalMergeEnabled = true;

/// Categories shown inside another one: id -> the id it's shown under.
const mergedCategories = {
  if (medicalMergeEnabled) 'history': 'health',
};

/// The category a record is listed under.
String shownCategory(String categoryId) =>
    mergedCategories[categoryId] ?? categoryId;

/// Category ids kept out of the app's lists and pickers by the switches
/// above. The categories still load, so existing records keep their names
/// and forms.
const hiddenCategoryIds = {
  if (!savingsCategoryEnabled) 'savings',
  if (medicalMergeEnabled) 'history',
};
