# Settings ownership and shared presentation

Settings ownership was reviewed November 12, 2026. Manual checks are in the
[operator checklist](OPERATOR_VALIDATION.md).

| Owner | Shared responsibility |
| --- | --- |
| Independent AppPresentation | Semantic typography, 80–200% text sizing/commands, adaptive pane navigation, help, notices and Appearance controls |
| NativeSpeech | Voice names/quality metadata and bundled sample catalog/resources |
| NarrationUI | Speech speed, setup status/actions, sample controls and image-description preference presentation |
| PronunciationUI | Shared dictionary editor, on-demand native pronunciation preview and JSON settings backup controls |
| Each app | Preferences, pane inventory, file/source access, active-work gating, scene and playback lifecycle |

Both General panes use `SettingsBackupSection`. Each app supplies a Codable
allowlist of portable preferences and applies it through its usual model setters.
Version 1 JSON carries the app name, preferences and saved pronunciation entries.
Import validates the selected and remembered models and uses the shared store's
revision check before applying preferences. See [backup behavior](PRONUNCIATION.md#settings-and-pronunciation-backups).

Libro has General, Document, Models, Pronunciation and Troubleshooting, in that
order. General owns appearance and completion alerts. Document owns narration text
choices and image descriptions, with short control tooltips and illustrative
document/narration examples that update with each choice. Examples start collapsed
behind **Show example**, whose trailing chevron rotates down when expanded.
Pronunciation remains in its dedicated pane; the shared dictionary list and editing
buttons use a centered 75% of the window width in both apps. The list uses a soft
gray rounded background with native row selection, adapting to light/dark appearance.
Future document text controls belong in Document.
Main-window speech, Download and export choices remain part of its batch workflow; Models owns downloaded-model inventory, deletion, storage overrides and offline checks and Troubleshooting owns the separate embedded-helper check.
VoiceRelay has General, Voice Model, Pronunciation, Publishing, VoiceServer and
Troubleshooting, in that order.
Voice Model owns model/voice selection, samples, guidance, downloads, storage and
offline setup checks. General owns Reading List, automation, optional login startup
and the default-on timed episode transcript choice. Publishing owns podcast
credentials, destination and channel details. VoiceServer owns private listener
setup, bearer keys and response modes. Troubleshooting owns library backup,
review and sanitized session logs.

The shared model chooser pins Model and Voice to common label/field columns,
including Chatterbox reference selection. Only the selected model's controls
contribute to section height. Model, Voice, model options and Play Sample form
left-aligned rows with a 6pt gap and 4pt column gaps, scaled to text size. Sample is part of
SpeechModelControls in both apps, with app-supplied playing/enabled state and an
action; duplicate app-local sample columns/rows are removed. The active rows flow
together without reserved space afterward; the section grows or shrinks below
the common menus. Speed's numeric value and Stepper hug their intrinsic width in the
value column. Qwen's Language/Delivery rows share the field alignment; native
language is bold and star-marked in the language menu instead of occupying its own
row. Regional detail remains in hover/accessibility help.
The model-details ⓘ sits beside the picker. Warnings may expand below
the controls. Libro uses an inline Format label to align the output dropdown with
Model and anchors the group to the leading edge, with 4pt horizontal spacing. The main-window wrapper
and horizontal scrollers use intrinsic content height; narrow windows put Output
format below the voice controls without reserving blank vertical space. Qwen's
Delivery label and instruction field share the same concise hover help in both apps,
including examples, the default when empty and the 128-character limit. Input gating
is separate from sample gating, preserving VoiceRelay's bundled playback while
other model controls are busy.

VoiceRelay model/voice/preview controls live in Settings → Voice Model. Both apps
share a compact model row: the Download banner appears when no files are
cached, and the adjacent ⓘ opens model details and
the speed/quality meters; onboarding uses Install Model. Other common actions use Repair local model and Play Sample/Stop
Sample. Installation is explicit; checks initialize offline without playback or
model downloads. A busy/failed/missing state gives a direct reason or recovery action.
Samples play recorded audio and do not preview selected speed or spelling rules.

File sizes and deletion appear only in Downloaded models. Its shared inventory
uses fixed, text-size-aware name/size/delete columns beneath the folder buttons;
numbers align right and action positions stay fixed across model names and sizes.
Narrow windows can scroll the inventory horizontally. Imported folders retain
Finder guidance and no delete action. Folder changes invalidate pending deletion
targets, and returning to the app refreshes the inventory.

Both apps also use NarrationUI's `SpeechSetupOnboardingView` for fresh-start model
setup. The shared component owns the Model Setup title, concise explanation,
progress/status, Choose Custom Model Folder, Install Model/Repair local model, Not Now and
Cancel actions, semantic sizing and dismissal when ready. Apps supply only typed
state and operation/dismiss callbacks; there are no app-specific content slots.
Folder paths remain in model Settings. Login startup belongs only in VoiceRelay's
General Settings, defaulting on once for fresh configurations while preserving
existing choices. Download/check tasks and joined cancellation remain app-owned.
Rendering never installs models, probes storage or changes preferences; model
cache/default selection is unchanged.

New Kokoro settings share Heart at 1.0×; valid existing saved values remain intact.
Text-size preferences stay app-owned; the pronunciation dictionary is shared.
The entire pronunciation pane is the single `PronunciationUI.PronunciationSettingsView`
used by both apps. The shared AppPresentation ⓘ popover explains matching and
entry format. Incomplete or malformed drafts remain unsaved. Duplicate entries,
conflicts, storage errors and preview errors retain visible feedback.
Whole Settings panes or sections can be shared views with app-supplied bindings,
preview configuration and action closures; persistence and lifecycle stay app-owned.
Image-description choices affect future preparation, preserve authored ALT/OCR and
do not rewrite existing recordings. Source/Publishing, completion alerts, storage,
backup and diagnostic privacy remain appropriate to each app.

## Cover and document controls

NarrationUI now supplies the common CoverArtworkPicker presentation and typed
NarrationOptionsControls. Both apps call the note setting **Footnotes**,
with **Read with the text / Read at the end / Do not read**, and use **Read appendices
and extra sections**. Libro places these in Document; VoiceRelay keeps them in
General → Document Narration. Only marked sections are affected; unclassified prose
and bibliographies remain included unless citation stripping is selected. Immediately
after Footnotes are **Strip inline citations**
and **Strip endnote citations**, both off by default. See [cleanup rules](DOCUMENT_CLEANUP.md).
Defaults preserve current behavior. Libro persists choices for future
batches; VoiceRelay captures them when adding queue records. These preferences
remain app-specific, unlike the shared pronunciation dictionary.

These controls also offer **Join split words in PDFs (experimental)**, off by
default and captured with future jobs. Both apps use the same source-mapped
PDF rule. English dictionary checks preserve recognized compound hyphens and leave
unknown spellings unchanged; unsupported layouts and non-PDF inputs retain their text.

**Generate brief summaries** defaults on in both apps. Libro places it in
Document, and VoiceRelay in General → Document Narration. Eligible new sources
can receive a short on-device summary in their export metadata. See
[chapters and show notes](CHAPTERS_AND_NOTES.md#brief-on-device-summaries).

Libro's per-document Cover Art selection lives with its document queue/export
workflow. VoiceRelay's Podcast Cover lives beside channel details in Publishing.
Both offer Choose/Replace/Remove; validation/storage remain in shared AudioOutput
and app-owned state. Podcast cover import errors are separate from server delivery
errors. AppPresentation remains independent of narration, documents and audio.

## Model-selection guidance

The [multi-model integration plan](archive/MULTI_MODEL_TTS_IMPLEMENTATION_PLAN.md#model-selection-guidance-speed-and-quality-meters)
specifies the common static generation-speed and narration-quality meters, text tiers and
model details to both apps. Model descriptions and meters live in the trailing ⓘ
popover beside the compact picker/download row, with no size, deletion or inline stats
panel. Hover help stays concise. NativeSpeech owns generalized guidance metadata;
NarrationUI owns presentation. These are shipped estimates, with no user-system
benchmark, automatic model load or network lookup. Both apps now use SpeechModelControls. Final visual/keyboard behavior remains
operator acceptance, separate from compilation and inert-view fixtures.

October 30 quality controls are also shared: mandatory Kokoro semantic phrasing
(no toggle), optional semantic phrasing for other models, explicit native-text
English expansion/retention switches in model details, optional Qwen delivery
presets, and advanced pronunciation/context/retained-passage review. Review tasks
use each app's existing joined pronunciation-preview lifecycle. Details and manual
acceptance are in [long-form quality](LONGFORM_QUALITY.md) and B09.
