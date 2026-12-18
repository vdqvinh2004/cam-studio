# Authoring and critic contract

`StudioProviders` exposes scene operations over the existing text runner. The app builds each request from
current project data and records the user's approval. Providers do not import Media; Core owns the schema and
all semantic validation. No new provider route, capability or CLI flag is added.

## Operations

| Operation | Input (stdin only, <= 64 KiB) | Output |
|---|---|---|
| `sceneDraft` | Scene spec text, style, shot brief, approved facts and character names/pose sets, label list | One SceneV1 JSON object (untrusted) |
| `sceneRepair` | The same plus the previous scene and a repair list (reason, allowed values/range, exact JSON paths grouped by shared rule) | One revised SceneV1 object |
| `sceneRevise` | The same plus lint findings as text | One revised SceneV1 object |
| `characterPropose` | Shipped base character bounded choices (proportions ranges, palette slots, outfit choices, poses, expressions) and optional request text | One CharacterDefinition JSON object (untrusted) |

Output contract: the adapter uses the closed SceneV1 schema and Core's strict decoder. The stdin spec supplies
numeric ranges, counts and cross-field rules not expressed in the vendors' shared schema subset, plus practical
render-budget guidance. Drafts and repairs use the same limits. Changing the schema or stdin spec invalidates
existing scene qualification records; qualify each used route again before rerunning a live trial. A code fence or prose around the object is not accepted by the app unless the adapter's
structured mode removes it deterministically; the prototype needed fence stripping with plain `claude -p`
JSON mode, so tasks must test the real structured mode. A partial draw is never produced.

## Limits

- Deadline from admission: 240 s initial (prototype calls took 40-132 s); stdout <= 2 MiB; stderr summary <= 16 KiB.
- One live cloud attempt at a time app-wide; the up to 3 calls of one request run in sequence.
- Cap: 1 `sceneDraft` plus at most 2 follow-ups of `sceneRepair` or `sceneRevise` combined (OD-2).
- No attachments or images in this slice (image-input critic is out of scope).
- Uncertain outcomes (timeout, lost response) are not retried automatically and end the request.

## Consent

Consent is one approval per shown, capped batch (Constitution 2.1.0 II(b), owner decision 2026-12-18). Before generating,
the approval sheet shows: "up to 3 calls (3 per shot)", that follow-ups may run, which data go to the vendor (shot
brief text, approved fact text and character names, scene data, finding text) and the provider route. One approval
covers exactly that bounded batch. Calls beyond the shown cap, on another route or vendor, or with new data attached
need a new approval. Cancel stays available at any time; declining or cancelling sends nothing further and ends the
request; the last valid candidate, if any, stays a candidate. Each call re-checks route enabled, runtime
qualification and billing guards; any failure ends the request with a distinct reason. 001 single text calls are a
batch of one. The exact wording is confirmed against the 001 provider contract (research R-04, T003, T004).

Confirmed approval wording (English; Vietnamese copy in [R-04-consent](../evidence/R-04-consent.md)):
"Generate a scene for this shot using **{vendor} — {text route}**? Allow **up to 3 calls per shot**: one draft and up to
two follow-up calls to fix validation errors or revise the scene using text feedback. CamStudio sends the shot brief,
selected approved facts, approved character names and permitted pose/expression IDs, and, for follow-ups, the previous
scene and validation findings or text feedback. No images or attachments are sent. Calls may use your included
subscription quota; no paid credits or extra usage are authorized. You can cancel at any time to stop further calls.
Nothing is applied until you accept a valid scene."

Output: Claude uses `--json-schema` (`structured_output` field only); Codex uses `--output-schema`, and its final text
must parse as one JSON object. Neither needs fence stripping. Scene deadline: 240 s is not reachable through
`ProviderProcess` for the text capability (120 s); scene operations use `ProviderCapability.scene` at 240 s, see [R-04-structured-output](../evidence/R-04-structured-output.md).

## Character proposal

`characterPropose` is a separate one-call operation for a new character proposal; it is never part of a scene draft
batch and has no follow-ups. The exact prompt shows the shipped base character (v1: `host-v1`) and all bounded
choices: proportion ranges, palette slots, outfit choices and the allowed poses and expressions. The reply is a
closed-schema `CharacterDefinition` JSON object decoded as data only (no code or free-form traits) and validated by
Core against the base's bounds; out-of-range values, unknown keys and unsorted or empty pose/expression subsets are
refused as `invalidOutput`. The result stays a draft until the user separately approves it into series canon; the
model never draws or changes an approved character. One user approval and one-use `ProviderConsent` cover exactly
one call, and reusing that consent or another operation's consent fails before any child starts. Calls may use the
included subscription quota only, with no paid credits or fallback.

## Request flow

1. Style must be released (OD-3). 2. User approves. 3. `sceneDraft`. 4. Core validates; on a validation refusal (not an uncertain outcome such as timeout or lost response) and calls left,
`sceneRepair` with the report; on success run lint. 5. If lint has findings and calls remain, offer `sceneRevise`
(user may skip; within the approved batch cap). 6. Each valid result is a candidate; only the user's accept commits it. 7. A request ending
without a valid candidate leaves the shot unchanged and shows the failure.

## Fixed lint (no model, in Media)

Text fits its slot in both editions (no clipping, at most the allowed line count), contrast ratio at least 4.5:1
for text over its measured backdrop, safe margins (6% default), nothing wholly off canvas, overlap of a text box
by a non-background node at most 25% of the text box area (initial; tuned in T050), scene not empty. Findings carry node IDs and plain text.

## Style trials (OD-3)

`scripts/scene-trial.sh` runs the committed prompt set for one style on one qualified route, only after the user
approves the total call count shown up front. It records per prompt: valid first try, valid within the cap,
calls used, durations, refusal reasons. It writes `evidence/<style>-<route>.json` and a summary the release check reads.
Default sets contain at least 10 prompts per style (20 recommended). No automatic scheduling.
