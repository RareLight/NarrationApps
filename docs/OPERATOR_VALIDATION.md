# Consolidated app validation checklist

Current instructions reviewed November 12, 2026. Prior operator results retain
their original dates. This is the shared operator checklist for Libro
and VoiceRelay. Earlier UI, beta, Settings, pronunciation and longform handoffs
are consolidated here; their implementation/build evidence remains in the
[implementation status](IMPLEMENTATION_STATUS.md) and
[longform record](archive/KOKORO_LONGFORM_IMPLEMENTATION.md).

The operator confirmed both apps build and run on October 16, 2026. Basic
relocation/build/launch smoke is accepted; individual feature, quality, data and
live-service cases below remain unconfirmed unless explicitly recorded elsewhere.

## Before starting

Select the app build and relevant checklist IDs before testing. A documentation
review does not require repeating model downloads, live Publishing or private-
document/listening checks. Use an authorized disposable setup for those cases.

Open `NarrationApps.xcworkspace` from the monorepo root. The
[layout/archival gate](REPOSITORY_LAYOUT.md#migration-validation-and-archival-gate)
records the earlier relocation; do not restore nested repositories or require the
archived originals to test current source.

For new operator validation, build and run in Xcode with the normal signing team
and configuration. The operator owns this build (confirmed November 3); automated
ad-hoc builds are intermediate engineering checks and must not be substituted for
Keychain, Publishing or other signing-sensitive acceptance. Choose the **Libro**
or **VoiceRelay** scheme. Record the build and source snapshot with the results.
The November 10 engineering bundles predate the latest pronunciation and Server
Audio changes. Preserve any bundle already under review. Earlier build paths and
their verification scope are in [implementation status](IMPLEMENTATION_STATUS.md).

For the November 10–12 changes, use **V14** for Server Audio removal during
generation, **L04**, **V04** and **B01** for pronunciation, and **CN01–CN04** for
chapters and show notes. Use **VS03** for VoiceServer client coverage, including
the JSON response added November 7.

Earlier feature validation used synthetic generated fixtures at
`.build/cover-navigation/fixtures` (EPUB notes/appendix/bibliography/duplicate
headings, Markdown headings and covers). Those generated outputs were not migrated;
maintained Swift fixtures/tests remain. Use equivalent disposable documents and
artwork for the operator checks below. Actual-document/player acceptance remains
separate from automated fixture tests.

- Quit older copies before running the selected Xcode build. Use the combined
  workspace for both apps.
- Use a separate output folder and disposable test articles. Keep existing models,
  finished audio and the live library intact. For fresh-install tests, use a
  separate macOS user/test installation rather than deleting working caches.
- Use your normal team/profile-signed VoiceRelay build for existing Keychain
  credentials and live Publishing tests. The ad-hoc engineering copies lack the
  team/application/Keychain entitlements required by VoiceRelay's protected store;
  Save Password and saved-credential Test Connection cannot be validated in them.
  Quit the ad-hoc copy before running the normally signed VoiceRelay scheme in
  Xcode with your usual team/profile. No credential reset or Keychain deletion is
  needed merely to switch builds. Installation/relocation and restore tests are
  conditional; mark N/A until a suitable test user/library is available.
- Dated engineering records include passed suites, builds, archives, signatures,
  offline workers and arbitration at their recorded revisions. The earlier A/B
  listening decision is complete; you do not need to
  repeat it. New Kokoro settings use Heart at 1.0× with the accepted pause profile;
  existing saved speeds and admitted jobs keep their values.
- New Kokoro spoken forms expand explicit kilograms, Celsius/Fahrenheit and
  AM/PM times. Delivery A matched listening, including letter A, is accepted;
  use B05 for remaining app-preview checks. Contextual `lead`/`read`
  and unsupported/ambiguous forms remain limitations. See the
  [normalization record](archive/TEXT_NORMALIZATION_RESEARCH.md).

## Libro

- [ ] **L01 — Launch and setup.** Existing models are recognized. In a fresh test
  user, try Not Now, installation, cancellation/retry and successful dismissal of
  setup. Compare the identical Model Setup layout/actions with VoiceRelay at normal and 200% text size;
  also try Choose Custom Model Folder. Download beside the main picker uses the shared Hugging Face cache by default. In Models, verify the disk-size list, folder override/reset, and confirmed deletion while idle; an active session in either app blocks deletion. Automatic speech-setup validation works offline after
  installation. Select a British voice and install its regional resources if asked.
- [ ] **L02 — Settings and appearance.** Visit General, Document, Models, Pronunciation and
  Troubleshooting. Test text size at 80%, 100% and 200%, ⌘+/⌘−/⌘0, minimum window
  sizes, light/dark, reduced motion/transparency, contrast, keyboard focus and
  VoiceOver. Help, long errors and controls remain readable. Change model, Kokoro
  voice and speed, quit/relaunch, and verify all three choices persist, including
  switching back from Soprano.
- [ ] **L03 — Voice samples.** Try every presented voice, including Soprano.
  Include all nine Qwen presets, eight Orpheus presets and Chatterbox default. Check that Models settings does not repeat the main selection menus.
  Both apps use the same compact model row: Download arrow when missing and
  adjacent ⓘ for description/meters, with no file size or trash action.
  Downloaded models shows name, size and confirmed Delete in compact fixed columns
  under the folder controls; verify different names/sizes and imported rows align.
  Confirm Libro's idle status cell stays blank while progress/issues still appear.
  At the same window/text size, switch every model: Model and Voice menus stay
  aligned at the same positions and widths, optional fields stay below them, and
  the section grows/shrinks to the visible controls without reserved blank space.
  Controls follow Model → Voice → model options → Play Sample, with compact,
  consistent gaps and a shared left edge.
  Speed's value/arrows sit beside its label; Sample follows options without a blank
  gap or a separate right-hand column. Libro's output control stays top-aligned. Repeat in
  VoiceRelay's Voice Model pane, with Chatterbox references and at large text sizes.
  Confirm deletion, verify the arrow returns, and verify blocked/failed deletion
  keeps the cached model. Imported folders remain read-only. Switch models/folders
  during a storage refresh; Download follows the selection and inventory deletion
  stays tied to its confirmed folder/model. Check narrow windows, large text and VoiceOver. Qwen
  native-language notes are distinct from narration language. Non-English and
  imported-reference selections offer live previews after installation; check
  cancellation and missing-model guidance. Changing language or delivery settings
  during playback stops the previous sample/preview. Import an authorized disposable WAV
  into Chatterbox and confirm the same profile can be selected in VoiceRelay.
  Play/Stop and switching voices work without installed models; finished-audio
  playback does not overlap. The common phrase starts “Hello, I can narrate…”
  and plays at recorded 1.0×, independently of generation speed/overrides.
- [ ] **L04 — Pronunciation.** Add, edit and remove a temporary override such as
  `SQLite` → `sequel lite`; use Play with the selected voice/speed.
  Check that the centered dictionary list and editing buttons occupy 75% of the
  window width and resize with the window, including at large text sizes. Narrate text
  containing both `SQLite` and `SQLites`: only the complete key should change,
  while original source prose stays intact. Check busy/missing-model guidance.
- [ ] **L05 — Import and queue.** Use Open and Finder drag/drop for text, Markdown,
  RTF, PDFs and DRM-free EPUBs, including folders. Check duplicate imports, long names, editable
  output names, selection/removal and keyboard shortcuts without disrupting typing.
  In an isolated queue with 1,001 eligible inputs, verify Start explains the
  1,000-document limit and keeps the queue editable. Skip existing outputs to
  get below the limit and check that the eligible count changes accordingly.
  Re-drop a saved document: its row must become queued again. Adding a different
  source must leave old finished rows finished and active jobs unchanged.
  Cancel or Clear Queue while a drop is still locating files: late provider replies
  must not restore rows. Replace an import during scanning and quit during intake;
  old work must settle without overlapping replacement scans or reappearing later.
  Drag single and noncontiguous selected rows to the beginning, middle and end;
  verify native insertion markers and execution order. Import another file and
  check the chosen order remains. During processing, reorder waiting items within
  the active batch; current/completed rows and next-batch membership stay fixed.
- [ ] **L06 — PDF/OCR quality.** Compare selectable-text, scanned, mixed and
  multi-column PDFs, including contents pages with dotted leaders, with their
  previews: reading order, paragraphs, lists, notes,
  beginnings/endings, and visible table/code omissions. An unusable PDF should
  fail clearly without discarding other documents. Footnotes follow the preview's policy.
  For a PDF with an embedded OCR layer, compare the same pages with **Force Fresh
  OCR** off and on in its row menu. Check that the badge, preview and next export
  use the selected mode, and that another PDF still uses its own choice. Compare
  names, line endings and column order against the page image.
- [ ] **L07 — Preparation progress.** On a longer mixed PDF, check file/structure,
  page/native-layout/OCR counters and the separate image-review pass when available. Pronunciation
  preparation reports passages before the final speech count. Cancel during a
  pass and queue two PDFs: stale updates must not overwrite cancellation or the next job.
- [ ] **L08 — Images and captions.** Test authored descriptions, repeated credits,
  distinct captions and an image lacking a description. Duplicates are suppressed
  without deleting prose. Apple Intelligence descriptions are brief and marked
  generated; disabling/unavailable Intelligence retains authored text and OCR.
- [ ] **L09 — Narration and exports.** Generate with Heart at 1.0×, Michael, Emma
  and Soprano. Listen for complete ordered speech, endings, clause/section/note
  pauses, no clipping/repetition and natural levels/dynamics. Play WAV, AAC and
  available MP3 exports inside/outside Libro. Existing recordings remain unchanged.
- [ ] **L10 — Original freeze reproduction.** Import your original 12-page PDF
  and 600-word Markdown together and generate. Watch Libro and LibroSpeechWorker
  separately in Activity Monitor; note peaks, memory pressure and behavior after
  completion/Stop. Repeat a batch to check for continuing memory growth. Synthetic
  measurements are reference evidence, not a pass for these private documents.
- [ ] **L11 — Current versus next batch.** During generation change Next Batch
  Settings and add another document. The active batch retains its voice/speed,
  output format and destination; pending changes apply only to subsequent work.
- [ ] **L12 — Stop, Quit and recovery.** Stop during preparation and speech, then
  run a fresh batch successfully. Close/reopen the window during work and test the
  Quit choices. Cancellation must settle, Quit must stop owned helpers, and finished
  files must survive. Queue Again/Queue Unfinished must not immediately start work.
  Check the circular Start/Stop, Pause/Resume and Skip controls and menu equivalents.
  Pause waits for the current operation, then resumes the same partial recording;
  Stop keeps unfinished items queued. Confirm Skip during analysis, narration and
  saving; the next item proceeds, existing outputs survive, and a stale confirmation
  must never skip the next item. Skip while paused leaves the next item paused.
  Check narrow windows, larger text, keyboard focus and accessibility labels.
  Cover editing stays below the divider, destination controls stay adjacent, and
  readiness/counts/activity occupy the bottom bar with full messages in Details.
- [ ] **L13 — File errors and replacement.** Test an empty text file, a locked or
  unreadable PDF, duplicate output names and an unavailable destination. Recovery
  messages/Details are actionable; cancelling replacement or a failed job preserves
  existing complete output. Re-selecting a destination restores normal generation.
  Queue files whose audio already exists: enqueue succeeds. Start Queue offers
  Overwrite Existing, Skip Existing and Cancel. Check a mixed batch and an all-existing
  batch; skipped rows are visible, Queue Again works, and Cancel preserves the queue.
  If a previously failed item is skipped, Queue Unfinished must queue it again;
  changing an eligible skipped text item's encoding must also allow reprocessing.
  Try an output folder inside a selected unpacked EPUB: it must be rejected,
  including a symlink alias. A new file placed at an unapproved output path during
  generation must survive; reviewing a later batch can approve its replacement.
- [ ] **L14 — Alerts and diagnostics.** Check completion alerts with permission
  allowed/denied. Try Check Embedded Helper and log Copy/Open/Reveal/Clear if wanted;
  controls explain unavailable/busy states. Keep diagnostic text/paths private.

- [ ] **L15 — Legacy text encodings.** Import older Windows-1252 and Mac Roman
  text/Markdown. Preview smart quotes, accents and paragraph contents; automatic
  detection may be ambiguous. Right-click → Text Encoding, choose the actual code
  page, then preview/generate again. Rescanning the same imported row preserves its
  choice; active batches cannot change encoding. Binary/damaged Unicode fails
  clearly, original files stay unchanged, and completed audio survives Queue Again.
- [ ] **L16 — EPUB books.** Import DRM-free EPUB 2 and EPUB 3 books through Open,
  folders and Finder/drop, including an unpacked `.epub` folder: it must enter as one book, show its cover
  when available, and preview/generate without importing its individual resources.
  Compare chapter order, beginnings/endings, headings,
  cross-chapter notes and repeated local note IDs against the book. Check section
  progress, authored ALT, duplicate images, optional local descriptions and Stop.
  External resources must not be fetched. A protected/malformed/unsupported book
  fails clearly without reporting partial narration as complete. SVG/fixed-layout
  text needs reading-order review; image-only page OCR/media overlays are not added.

- [ ] **L17 — Export covers.** Select one document, choose the portrait fixture or
  your JPEG/PNG, and export MP3, M4A and M4B. Confirm artwork, duration and seeking
  in your players; audio levels must remain unchanged. Test Replace/Remove,
  relaunch, selecting a different document, and explicit multi-selection. WAV
  keeps the choice but explains it is not embedded. Choose an EPUB's Use Book
  Cover; missing/unsupported cover metadata offers a clear message. Bad images,
  cancellation and failed export preserve previous output and original images.
  On the automatic-cover candidate, also import a PDF with a designed first page,
  a metadata-marked EPUB and an EPUB whose cover image is embedded on its opening
  page. Check automatic thumbnails preserve the full rectangular artwork/title.
  Replace manually, add/rescan inputs, and confirm that choice wins. Remove and
  re-add the document: no automatic re-selection until Use Book Cover is chosen.
  Blank/locked/unsupported artwork must not prevent other documents importing.
  Document rows should show a small uncropped cover beside the title whenever
  artwork is available, including with WAV selected. Check automatic detection,
  manual Replace/Remove and scrolling/reordering; uncovered or unavailable art
  should show the document symbol, never another row's previous cover.
- [ ] **L18 — Contents and source.** Preview the synthetic EPUB/Markdown and an
  authored-bookmark PDF. Contents should navigate the correct Original Source
  section/page, retain nesting and explain page precision. Switch back to Narration;
  chapter order remains unchanged. Compare the adjacent duplicate heading with its
  visible omission and retained original source. Check exported chapter markers in
  [CN02](#chapters-and-show-notes).
- [ ] **L19 — Document settings.** In Settings → Document (between General and
  Models), compare Read with the text, Read at the end and Do not read for
  Footnotes. Immediately below are Strip inline citations and
  Strip endnote citations, both initially off. Test each independently and together:
  author–year/verified numbered references and bibliographies/citation-only notes
  should be skipped, while explanatory notes, parentheses, dates, quantities and
  unlinked numbers remain. Check saved choices and newly captured batches.
  Turn Read appendices and extra sections off/on. Check
  short hover help and the changing document/narration examples for each control,
  including PDF word joins and image descriptions. Examples start collapsed behind
  Show example; clicking or keyboard activation expands the preview and rotates
  the trailing chevron 90° clockwise. Check collapse, independent disclosures,
  VoiceOver expanded/collapsed state and reduced-motion behavior. Examples remain
  readable at 80–200% text sizes and do not start document analysis or speech/model work.
  General retains appearance/alerts; Document has no pronunciation shortcut.
  Preview and generate a new batch: the note/appendix treatment should agree,
  bibliography/unclassified prose stay present, and omissions are explained.
  Changes must not alter an active batch or finished output. Listen for intact
  body text, note boundaries and the accepted unchanged vocal pacing.

- [ ] **L20 — Responsive PDF narration previews.** Open a long digital PDF with
  printed word wraps and a mixed/scanned PDF. The row should say Analyzing text;
  narration should appear after the first rounded-up 5% (at most five pages),
  before the rest of the book or optional image descriptions finish. Check visible
  partial/page-count status, growing narration and Original Source, and final
  Contents/navigation. The segmented label must not wrap vertically; narration
  must retain scrolling space with many analysis notes expanded or collapsed.
  Resize at small/large text sizes. Review possible margin/page-join changes while
  the prefix grows. Done/Escape/dismissal must cancel background work without
  reopening the sheet or overwriting a subsequent document. Test cancellation and
  a later failure: partial content must not be labeled complete. Compare the final
  preview with normal narration for both engines; generation and existing audio
  must remain unchanged. OCR and file-provider opening can still delay the first
  readable prefix. Report actual-book timing and layout separately from fixtures.

- [ ] **L21 — Deferred speech loading and CPU preparation.** Build Libro in
  Xcode with the normal signing configuration, then run that build. In
  General → Text preparation, compare Maximum CPU workers = 1 and Automatic on
  the same disposable ebook with Qwen/Aiden. Capture time spent preparing text,
  CPU utilization and time to first generated audio; Automatic is a maximum,
  not a promise of full CPU utilization. Text preparation should precede the
  full speech-model load, with progress saying Preparing text tokens and model
  utterances. Confirm stable narration text/counts and unchanged selected voice,
  language and speed. Exercise Pause/Resume and Stop during preparation, then
  start a fresh job. Check each other installed model, including Kokoro Pause/
  Resume; Kokoro can use its small neural pronunciation model during preparation.
  Confirm generation/listening and no changes to finished recordings. No model
  download is required for this check; use installed models only. Intermediate
  ad-hoc engineering builds do not validate signing, Keychain or GUI behavior.

## VoiceRelay

- [ ] **V01 — Launch and setup.** Existing speech assets are recognized. In a
  fresh test user, check Not Now, explicit Install Model, custom-folder selection with automatic validation, cancellation/retry
  and successful dismissal. Automatic validation works offline; startup/checking must
  not silently download. Check the British voice resource-install path when needed.
- [ ] **V02 — Settings and presentation.** Visit General, Voice Model, Pronunciation,
  Publishing, VoiceServer and Troubleshooting. Confirm model/voice selectors, download/delete, size, details/meters,
  Play Sample, downloaded-model storage and setup checks are in Voice Model and
  absent from Articles. Check 80%/100%/200%, ⌘+/⌘−/⌘0, small/large windows, keyboard,
  VoiceOver and appearance/accessibility options. Open/close Settings and Help during
  work: they remain responsive and Help performs no processing or network operation.
  Left-click and right-click the waveform menu-bar icon: both open the same popover,
  immediately without a spring animation, including before any ordinary window
  opens after login. Check repeated toggling,
  Escape and outside-click dismissal, Sync Now progress, and Articles/Server Audio/
  Settings opening and focusing correctly after dismissing the menu.
  At 80%/100%/200%, check compact command width, wrapped long status/progress text
  and no width jump during Sync. Each opening starts without a focus outline;
  Tab/Shift-Tab reveal focus and traverse enabled commands, with Space activating
  the focused command. Hover feedback and VoiceOver remain available.
  Check the extra horizontal room and larger icon without clipping. Copy Podcast
  URL copies the configured public feed address and dismisses the popover; it is
  disabled before configuration. General's citation toggles share the other
  narration controls' grouping.
  Check window routing across Spaces: close all VoiceRelay windows on Space A,
  switch to Space B, open the menu and choose Open VoiceRelay — the library
  appears on B. With Articles open on A, use the menu's Settings command from B:
  macOS switches to A and Settings appears beside Articles — existing windows
  are never dragged between Spaces. Now close every VoiceRelay window on A
  (Articles and Settings — no ordinary window may remain), switch to B and use
  menu Settings: the cached window reopens beside you on B instead of pulling
  you back to A. With several windows on A and B, close all of them on both
  Spaces and repeat from B: every window returns to B. Article preview and
  Help follow the same rule. A minimized or hidden-app window still counts as
  its Space's window: it restores on its own Space rather than moving. Mission
  Control, multi-monitor and fullscreen-space behavior are not claimed here.
- [ ] **V03 — Voices and samples.** Check saved voice/speed preferences, new Heart
  1.0× defaults, the shared voice names and 0.05× speed steps. Try every presented
  sample, Stop and switching voices while idle/busy. The new common phrase is
  bundled and plays at 1.0× without models or pronunciation overrides.
  Repeat with Qwen, Chatterbox and Orpheus; all presets and shared meters must
  match Libro. Switch models and relaunch: each model restores its own controls.
  New selections apply to later articles; retry an existing queued article after
  changing Settings and confirm its captured narrator remains. Check reference
  import/live preview and a restored job whose reference clip is missing; it
  must fail clearly until the original clip is reimported. References are excluded
  from ordinary library backups. Keep production libraries out of this test.
- [ ] **V04 — Pronunciation.** Add/edit/remove a temporary spelling override and
  use Play. Confirm newly prepared narration uses it once, source prose is retained,
  and preview cancellation/busy/missing-model states recover normally.
- [ ] **V05 — Reading List and permissions.** Check launch, manual and periodic
  refresh with the real selected Safari source. Saved dates/original sites remain
  correct and VoiceRelay does not edit Safari. An unreadable source retains known
  entries and does not admit stale ones. Source choice persists across relaunch.
- [ ] **V06 — Articles, admission and reprocessing.** Save disposable articles in
  Safari. Check automatic preparation in Articles, date/website filters, search,
  selection and keyboard actions. Switch panes and confirm unchanged saves do
  not start another admission. After narration, look for the green **Narration
  Complete** checkmark and blue **Re-process Audio** arrow. A duplicate save
  with matching audio should skip generation. Repeat with different saved
  titles that resolve to the same headline on the original site. Verify that
  the completed episode stays available. Change voices and click the arrow
  on the original article. Confirm that only the requested source is reprocessed,
  and that the older audio and transcript survive until the replacement is
  confirmed in the feed. Interrupt upload and verify the original stays available.
  With one preparation failure and one failed narration, click **Needs
  Attention** above Articles while a date or website filter is active. Check the
  count, error details and retry actions. Retry the items and confirm the count
  updates. **Show All Articles** restores the previous search and filters.
- [ ] **V07 — Article extraction.** Preview short/long articles from different
  sites, including a PDF URL, a blocked/failed page and an archived copy if enabled.
  Verify completeness, title/source, saved date, reading order and provenance.
  Retained text works offline; a teaser/challenge page is not a successful article.
- [ ] **V08 — OCR and image narration.** Check scanned/mixed PDFs, authored ALT,
  distinct captions, duplicate credits and missing descriptions. Toggle Apple
  Intelligence descriptions and try unavailability; OCR/authored content survives.
  New preferences affect newly added articles, not finished audio/retained text.
  Remove a Preparing test row or Quit during a scan: late results must not re-admit it.
- [ ] **V09 — Normal unattended work.** Add disposable articles and let discovery,
  preparation, speech and delivery run with windows closed. Listen to complete
  narration at the captured voice/speed; no artificial leveling or missing endings.
  Progress distinguishes preparation, speech, finalization and publishing; future
  unknown queue totals must not masquerade as a measured overall percentage.
  Correct the title of a waiting article while another is generating. Confirm
  it keeps its place, uses the revised title and appears only once.
- [ ] **V10 — Manual Sync and interruption.** Sync Now processes eligible work
  even with automation off, without changing preferences. Repeated clicks coalesce.
  Test Stop and Quit during speech/finalization, then relaunch/resume/retry: no
  duplicate episodes, automatic failed-row replay, or replacement of completed audio.
  In a disposable library, remove a published article from Safari, refresh,
  save it again and change the test destination. Verify Upload Queue identifies
  missing text for released audio while another retained article recovers.
- [ ] **V11 — Publishing and credentials (live).** With normal signing, test
  an existing protected credential: background publishing must not prompt; follow
  the re-save instruction in Publishing once. Cancelling Save preserves the old
  credential. Save again, quit/relaunch, reboot/sign in and lock the screen: delivery
  should read the saved password without per-session authorization. Test Connection
  remains responsive and uses sanitized errors; signed-identity changes are a separate
  Keychain acceptance check. Never test existing credentials with an ad-hoc artifact.
  A readable-folder result alone must not claim successful upload/public playback.
- [ ] **V12 — Publish and listen (live).** Publish one disposable article. Check
  media verification, feed membership, Uploads clearing only after confirmation,
  then Server Audio and podcast-player playback (for example Overcast), title,
  original saved date, artwork when present and complete enclosure audio. Hover
  the green icon beside the Server Audio title for **Published · verified**.
  Confirm VoiceOver reads the status and the row has no separate status line. Repeat
  Sync/relaunch: confirmed episodes are not re-synthesized or re-uploaded.
- [ ] **V13 — Delivery failure/retry (live).** Disconnect/reconnect during a test
  upload or use an unavailable test destination. Pending/failed state survives
  relaunch, healthy items continue, retry succeeds once and progress does not call
  100% sent “published.” Filters/counts and per-item actions stay current.
- [ ] **V14 — Removal and destination changes (disposable test data only).**
  Use a disposable library with Publishing enabled and reconciled against a test
  destination so Generate Audio is available.
  Distinguish Queue removal, Safari-source removal, local upload-copy discard and
  Server Audio removal. Published copies survive source/queue/local-only removal;
  server deletion retires feed membership first and stays pending until confirmed.
  Start Generate Audio with several disposable articles. While it runs, open
  Server Audio and remove a completed episode with **×**. Confirm generation
  continues, newly completed episodes appear, and queued or still-finalizing
  episodes cannot be deleted. Try **Remove Selections** on multiple eligible
  rows. They should disappear together immediately, without an animation, and
  other rows and selections should remain usable. When the last row disappears,
  the list area should stay in place as the empty state appears. The lower status
  bar shows cleanup progress.
  Scroll to the middle and then the bottom of a longer list. Click **×** on several
  rows one at a time, including as an earlier deletion finishes. Confirm each
  clicked row closes up immediately and the remaining delete buttons hold their
  positions as successful cleanup, footer updates and refreshes finish. Repeat
  with short and wrapped titles and at 200% text size.
  During a slow refresh, confirm pending rows stay hidden. In a disposable setup
  with a failed cleanup, only affected rows should return with an orange warning
  icon beside the title. Check **Deletion failed** and the reason on hover and
  with VoiceOver. Deleting the row again should
  retry cleanup.
  Changing to a test destination preserves old-host copies and avoids old-host deletes.
- [ ] **V15 — Backup/restore (dedicated test library).** Back up while idle, then
  restore through Troubleshooting and review Articles/Queue/Server Audio. Identity,
  saved dates and retained text survive; credentials/preferences remain separate.
  Sync/automation/delivery stay gated until Finish Library Review. Preserve the
  backup and previous library; do not experiment on your only live copy. No CLI is required.
- [ ] **V16 — Diagnostics.** Try sanitized session-log Copy/Clear while idle;
  messages and busy states are clear. Source/setup/publishing failures route to the
  relevant Settings pane. Keep real URLs, credentials and source text out of reports.

- [ ] **V17 — Podcast Cover.** With no previous cover choice, confirm the bundled
  icon-derived cover appears in Publishing. Replace it and relaunch: the custom
  cover stays selected. Remove it and relaunch: it stays removed. Then choose the
  square fixture or an opaque JPEG/PNG of at least 1400 pixels per side. Reject the transparent fixture
  and portrait image clearly. Test Replace/Remove/relaunch. On a disposable live
  destination, confirm show-cover upload precedes RSS, podcast display refreshes,
  and episode pictures remain article-specific. Failed cover upload preserves
  the previous feed and retries. Cover-only edits must not regenerate/re-upload
  episode audio or change GUIDs/dates. Destination changes preserve old files.
  Publishing configuration/art remains separate from library backup/restore.
- [ ] **V18 — Article Contents.** Open an article with real headings and a PDF
  with authored bookmarks. Contents navigates the corresponding semantic source
  block/page, while narration order stays intact. Missing destinations must not
  open an unrelated section. Check the retained source and visible duplicate-
  heading notices against the narration preview.
- [ ] **V19 — Captured narration choices.** In General → Document Narration,
  change Footnotes, citation choices and Read appendices and extra sections, then add new articles with marked
  notes/appendices. Confirm preview and generated content agree, bibliography and
  unclassified text remain, and queued articles keep their captured settings
  when preferences change. Already published audio remains unchanged.

- [ ] **V20 — Login startup.** On a normal signed installed app, confirm
  fresh configurations request startup once. The control appears only in General Settings,
  never Model Setup. Existing configurations retain their OS setting;
  follow any Login Items approval prompt. Sign out/in: VoiceRelay starts in the menu
  bar with no restored Articles/Settings/Preview/Help/setup windows, and configured automation
  resumes. Quit stops it until manually opened or the next login. Toggle off and
  sign out/in: it stays closed. Change consent in System Settings and reopen Settings:
  actual OS state/approval is reflected without silent re-registration. Repeat with
  speech setup incomplete; a login launch must not open the setup window.

- [ ] **V21 — Article titles.** Add disposable PDFs whose metadata repeats their
  original or redirected filename, including differences in case, separators and
  `.pdf`. Confirm a useful Reading List title or clear printed headline is used;
  ambiguous layouts retain a fallback. With Article titles generation enabled in
  General, review actual on-device title quality and the generated-title label;
  with Apple Intelligence unavailable, preparation must still complete. Check
  Articles, the saved preview and spoken introduction agree. Stop
  processing and use Edit Title before the first speech attempt; confirm the
  correction survives refresh/relaunch and appears in newly generated audio/RSS.
  Started work and published recordings must keep their titles. Tall scanned
  paragraphs must not be mistaken for large headline type. Safari stays unchanged.

- [ ] **V22 — Timed podcast transcripts.** In General → Episode transcripts,
  confirm Publish timed transcripts defaults on and persists across relaunch.
  Queue one article, turn the option off and queue another: only the first gains
  a transcript. Verify the host serves `.vtt` as `text/vtt` with the episode's
  access protections. In a compatible player, check segment text, pauses, live
  scrolling and tap-to-seek against actual audio. Check your installed Overcast
  version separately (reported App Store 2026.10.1, build 1182);
  supplied-transcript support is unconfirmed. Test
  a failed sidecar upload and Sync Now retry without new speech. Old recordings
  and source documents must remain unchanged. Word-level timing is not provided.

## Both apps together

- [ ] **B01 — Shared dictionary.** In both apps, open the Pronunciation ⓘ with
  keyboard and mouse. Check the matching and format rules, including accepted
  English characters and length limits. Leave a draft incomplete, then try an
  invalid spelling such as `sequel 2`. Confirm the last saved rule stays active
  and the format issue produces no inline error. Fix the draft and confirm it
  saves. Duplicate entries, conflicts, and storage or preview errors still give
  visible feedback. Check the centered list's gray rounded background, row selection, scrolling
  and keyboard focus in light/dark appearance. Save a pronunciation change in one
  app and confirm it appears in the other.
  Try competing edits: Reload/conflict handling
  must preserve saved work. Edit during speech: current work retains its snapshot,
  and the next batch/article adopts the change. Restore temporary test entries afterward.
  In an isolated account, use **General → Backup & Restore Settings** in each
  app. Confirm **Export JSON…** opens in **Downloads** even after saving to
  another folder. Change settings and rules, cancel an import, then restore each
  part separately and together. Verify persistence after relaunch, dictionary-only
  import from the other app, conflict handling and unchanged server and folder choices.
  With an isolated disposable unreadable dictionary, verify that only same-app
  settings can be imported and the unreadable file stays unchanged.
- [ ] **B02 — Libro priority.** Start a long VoiceRelay job, then generate in
  Libro. VoiceRelay finishes its current GPU operation, waits, and resumes in order
  after Libro finishes. Opening an idle Libro window must not block VoiceRelay.
- [ ] **B03 — Waiting and cancellation.** Repeat while stopping/quitting Libro,
  and while cancelling waiting VoiceRelay work. Waiting work must resume or cancel
  cleanly without lost completed audio. Check preview/OCR/image work while the other
  app narrates. Observe each app/helper separately; idle cached models may remain resident.
- [ ] **B04 — Shared controls, independent preferences.** Compare overlapping
  labels, help, errors, voice/sample controls and text sizing. Existing app-specific
  preferences remain intact. Preview/sample playback should stop conflicting playback within each app.

- [ ] **B05 — New spoken forms (both apps).** In Libro, import the synthetic
  a disposable text document with the examples below. If retained locally, the
  archived `.build/text-processing/delivery-a/listening/` fixtures can also be used.
  In VoiceRelay, preview a disposable authorized article containing equivalent
  quantities/times. The operator accepted the matched listening and
  `.build/text-processing/letter-a/listening/index.html` (archived corrected letter A clips).
  The app preview checks below remain unreported. “Package A” and
  “Plan A” should say the letter name (“ay”); “A car” / “a book” remain articles.
  Compare original source and preview: `2.4 kg` → `2.4 kilograms`,
  `1kg` → `1 kilogram`, `18°C` → `18 degrees Celsius`, `−4 °F` →
  `minus 4 degrees Fahrenheit`, `9:30 am` → `9 30 a.m.`, `9:05 pm` →
  `9 oh 5 p.m.`, `12:00 pm` → `12 p.m.`. Check change notices, US/British voice
  context and a temporary user override (which must win). Fresh markup previews
  capture inline-code protection; older retained markup without this metadata
  may abstain with a notice. In Kokoro and a native-text voice, compare
  `https://archive.example.org/vol-2?page=12#notes` with “archive dot example dot
  org.” Confirm the full address remains in the source and the preview speaks
  only the hostname. Try a URL inside inline code and an explicit pronunciation
  override. Matched Heart/Michael/Emma
  listening at 1.0× is accepted; check app-generated equivalents: numbers, sign,
  unit, AM/PM and sentence cadence must be clear, without level changes. Restore
  temporary overrides afterward. Delivery B is already implemented; this item
  does not restart its historical approval gate.

- [ ] **B06 — Paragraph and PDF reading flow (both apps).** Use the
  `.build/text-processing/delivery-b/listening/index.html` if retained locally
  (archived Delivery B fixture page), or equivalent disposable fixtures.
  In Libro, preview `paragraphs.txt` and `reading-flow.pdf`: blank lines remain
  paragraphs, single line wraps stay within them, `[12]` and hard hyphens remain,
  and only the discretionary soft hyphen disappears in speech. Compare PDF source
  and narration: known recurring titles/decimal folios are omitted with notices;
  all body sentences remain in order, including the demonstrated page continuation.
  Listen to Heart before/after at 1.0×; levels and accepted gap durations are unchanged.
  Check representative digital/scanned/mixed/rotated/multi-column books, contents,
  captions, notes, refrains and legal text: uncertain layouts/unknown margin prose
  should stay present rather than being guessed away. Review layout warnings and
  measured progress; cancel during preparation and ensure the next job stays correct.
  In VoiceRelay, use a disposable authorized PDF source/review to check the same
  notices, retained original and spoken flow. Old retained snapshots lacking geometry
  should remain unchanged until an explicit new extraction. Earlier EPUB, image,
  GUI, private-file and live-service checks remain separate. Report false omissions,
  missed joins and unexpected pauses without sharing private text.

- [ ] **B07 — Experimental printed PDF word joins (both apps).** In Libro Settings
  → Document or VoiceRelay General → Document Narration, enable **Join split words
  in PDFs (experimental)** for a new disposable
  job and compare source, spoken preview and Kokoro/Soprano listening. Printed
  `particu-` / `larly` should become `particularly` with a repair notice. Original
  source/navigation must stay intact. Compare the default-off behavior and check
  that a saved choice survives relaunch and affects future jobs. Explicit paragraph
  gaps, heading/column changes, OCR and missing geometry should abstain. An excluded
  auxiliary continuation must leave the preceding hyphen intact. Recognized compounds
  such as `well-` / `known` should become `well-known`; unknown spellings abstain.
  Check supported two-column order, full-width headings, tracked titles and ordinary
  word pairs. Repeated isolated chapter/volume labels and folios disappear without
  enabling any setting; body refrains and real headings remain. Existing recordings and queued
  captured choices must remain unchanged; no old snapshot is implicitly refetched.
  Automated preparation equality and decoded audio are not listening acceptance.

- [ ] **B08 — Scientific equations and tables (both apps).** Compare original
  pages with narration for the authorized scientific PDFs or equivalent
  disposable documents, using a fresh import/analysis. Retained snapshots are not
  implicitly re-extracted. Use the explicitly selected current build. `.build/FlowNarrationValidation/` is an
  earlier per-feature candidate, not a required or automatically current bundle.
  Clear linear notation should name operators/variables;
  detected complex expressions should produce one original-text reference notice
  per document, without repeating after prose, new pages or headings. Each omitted
  expression must retain its original range/page and surrounding explanations. Inline equals
  signs must not become display-equation cues. Check simple labelled tables,
  verbose entries, missing headers and ambiguous image/merged grids. Prose entries
  should read naturally without repeated row/column labels, including brief headings
  and quantities in a prose inset. Numeric values need reliable labels. Check top,
  middle and bottom OCR insets, nearby captions and explicit note links: paragraphs
  stay intact; bottom-quarter insets follow the page body. Long numeric tables
  must state how many brief rows remain in the source. Inspect targeted table OCR
  against its image, cancel during analysis, and confirm native prose remains
  available. Listen with both supported engines in Libro; no inferred formulas,
  units, values or scientific conclusions should be presented as source facts.
  See [scope and limits](SCIENTIFIC_NARRATION.md) and the
  [expanded corpus findings](archive/ACADEMIC_PDF_EVALUATION.md); automated preparation passes
  do not establish mathematical transcription, GUI or listening acceptance.

## Model evaluation (developer utility)

- [ ] **B09 — Long-form quality candidate (both apps).** See
  [quality controls and limits](LONGFORM_QUALITY.md) and the
  [paired comparison commands](../tools/TTSBenchmark/README.md#product-phrasing-comparisons).
  **Partial listening result, October 30:** the operator preferred semantic
  phrasing for Kokoro/Heart and rated the other four pairs Same. Pronunciation
  and model-specific pacing issues remain; see the
  [recorded results](archive/LONGFORM_QUALITY_LISTENING_RESULTS.md). GUI, recognition and
  broader acceptance remain unconfirmed. The operator subsequently approved
  semantic phrasing as Kokoro's only preparation path. Retest compound flow
  (“behind-the-scenes”, “state-of-the-art”) after the hyphen correction.
  Compare the numbered A/B recordings in generated `comparison.html`, preserving
  blinding until all choices/notes are saved. Evaluate multi-minute continuity,
  names, read/lead ambiguity, quantities, dialogue, closing quotations and joins;
  note fatigue and total generation time. Do not infer acceptance from EOS or
  basic audio flags. In each app, confirm Kokoro has no semantic switch and always
  uses that policy, including with older preferences. Other models retain an
  initially-off switch whose saved selection survives relaunch. Optional spoken forms stay English-only and
  Qwen presets preserve custom delivery until explicitly changed. Test advanced
  language/document/model pronunciation scopes, sentence preview and approved
  repeated-name drafts with disposable text. Enable retention for new disposable
  narration; select/play/check a passage, stop during recognition/regeneration,
  start normal work and quit to check joined ownership. Missing local recognition
  assets must report unavailable without download/service fallback. Explicitly
  regenerate one passage, optionally replan/apply updated rules, and export to a
  new WAV. Compare untouched passages, structural gaps and original recordings;
  no published audio/feed/transcript may change. Remove retained takes and check
  finished exports remain. Retention can be partial after failure/resume; it must
  not turn an otherwise successful audio render into failure. Accept candidate
  defaults only after recording this result; current accepted defaults remain.

- [ ] **M01 — Narrator preferences and finalist confirmation.** Use the
  [Swift benchmark guide](../tools/TTSBenchmark/README.md) to open the generated
  blind local-web bracket (`bracket.html` in the run folder, rather than the
  developer source `bracket-template.html`). In Safari, check that the opening
  notice disappears, controls align with the audio players, and a narrow window
  stacks the players without horizontal scrolling. Compare the same passage in each pair; record a
  preference, tie, neither or pause and resume as needed. Check browser save/reload,
  progress-file backup/restore, notes and revisions. Names and original audio
  paths stay hidden; reveal is available only after completing the bracket and
  explicitly selecting its identity file. Cold/warm variants and
  product-reference duplicates are performance evidence, not extra entrants.
  After choosing a top narrator and runners-up, generate the separate held-out
  blind finalist pack and coherent long-form recordings. Record naturalness,
  phrasing, wrong/repeated words, pacing, consistency and fatigue; note playback
  volume changes because audio levels remain unadjusted. Keep undecided results
  unassessed. This evaluation does not change either app's defaults or approve
  model integration/licensing for distribution.
  Reconfirm Ryan, Chatterbox default and leah through production preparation and
  paragraph assembly using held-out long prose, then other voices/languages as
  needed. New Chatterbox output disables the old SDK's normalization/fade, so
  compare loudness as well as prosody. During a background Orpheus article,
  request Libro Qwen narration and check waiting, completed-utterance yielding,
  Stop/Quit and reload behavior. Repeat alternating jobs and model switches while
  observing app responsiveness and host/helper memory. Keep actual-document and
  linguistic-quality findings separate from short native smoke results.

## Conditional installation and distribution checks

- [ ] **D01 — Relocated packaged apps.** On another supported Apple Silicon Mac
  or clean test account, run copies outside the checkout without Xcode. Explicitly
  install models, generate/listen offline and check setup/sample behavior. Existing
  working installations/caches need not be deleted for this test.
- [ ] **D02 — Public distribution, only when planned.** Validate the intended
  signing identity/entitlements, Developer ID/notarization or App Store route,
  downloaded-app Gatekeeper behavior and stable credential access on a clean Mac.
  Ad-hoc archive verification does not establish these. Engineering release/package
  gates remain in [VoiceRelay's release checklist](../VoiceRelay/docs/RELEASE_CHECKLIST.md).

## VoiceServer staged acceptance

The VoiceServer Settings pane, listener and coordinated scheduling are wired in
production builds; the checks below remain manual because synthetic fixtures and
ad-hoc builds cannot exercise real Keychain, network reachability, listening or
live clients. Use the matching
candidate/evidence identified in [current status](IMPLEMENTATION_STATUS.md).
The ad-hoc candidate is for fixture/GUI work only: use a normally team/profile-
signed VoiceRelay build for Save Password, Test Connection and live Publishing.
The reported November 3 password/connection failure was traced to the running
ad-hoc candidate's missing team/application/Keychain entitlements; it is not
acceptance of the server or credential policy.

- [x] **VS01 — Offline response-codec listening.** The operator reported
  “Audio is all good” on November 3, 2026, after reviewing the paired clips in
  `.local/validation/voiceserver-continuation-20261102/listening.md`.
  This accepts those offline bounded-unit WAV/MP3 comparisons, not raw incremental
  Qwen, HTTP/client playback or long-duration streaming. In each explicitly generated
  coordinator evidence folder, compare `api.wav` with `api-stream.mp3` at normal
  volume. Check speech onset, missing/repeated audio, clicks, unexpected pauses
  and level changes; MP3 is lossy and its non-seeking stream has encoder delay/
  padding without a finalized gapless header. The phrase is synthetic, not private
  user text. Soprano is a Libro helper check, not added VoiceRelay model support.
  Record model/file and the issue position. Raw `api-stream.pcm` has no header and
  needs an explicitly configured 24 kHz mono signed 16-bit little-endian reader.
- [ ] **VS01a — Preparation/review GUI compatibility.** In the separate
  preparation candidate identified in current status, preview disposable text,
  Markdown, digital PDF and EPUB inputs; close/reopen a preview and confirm each
  passage appears once. For an explicitly generated disposable recording with
  “Keep chunks for narration review” enabled, use “Load retained narration”,
  “Play passage”, regeneration and Stop/close; confirm cancellation settles and
  original recordings/reviews remain intact. Synthetic inputs are available in
  `.local/validation/voiceserver-preparation-20261103/operator-fixtures/`.
  File-provider permissions and GUI behavior require the operator. This checks
  compatibility of preparation/review changes; use the current coordinated builds
  for API waiting and default scheduling acceptance below.
- [ ] **VS01b — Intake, artwork and queued-title compatibility.** Build the Libro
  and VoiceRelay schemes from the current source in Xcode with normal signing.
  In Libro, import a disposable folder, replace/cancel an in-progress scan, and
  choose, detect and remove cover art; confirm the selected documents and existing
  artwork remain correct. In VoiceRelay, rename a disposable Ready article before
  its first attempt, reopen its preview and confirm the new title appears once
  with the original prose. Cancel/close owned work and confirm it settles. These
  checks cover normal UI compatibility; API waiting and default coordinated
  scheduling are covered separately below.
- [ ] **VS02 — Coordinated app lifecycle and recovery.**
  With disposable data, exercise automatic waiting/resume across both apps,
  manual Pause/Stop/Skip while suspended, model maintenance and Quit. Confirm
  captured selections, replacement consent, verified recordings and progress
  survive recovery; opening a captured Libro batch must never begin generation.
  Use **Queue Actions → Interrupted Batches…**, restore original file access and
  confirm that only **Resume** starts speech. Check explicit checkpoint discard
  and retained damaged records without changing source or completed audio.
  Reimport a file before resuming its batch, then stop and add another file.
  Verify one row per file, the captured job settings and unrelated queue order.
- [ ] **VS03 — Live API/private access.** Use an ordinary
  configurable client for default MP3/PCM streaming and buffered WAV. With
  complete-file responses enabled, request `response_format: "json"`, decode the
  `audio` field as MP3, and verify `content_type` is `audio/mpeg`. Confirm an
  explicit `stream: true` request for JSON is rejected. For streaming,
  confirm first speech, continuous playback, slow-reader/disconnect cleanup,
  authentication/rotation, selected VPN addresses and sleep/wake behavior.
  Keep request text and credentials out of shared reports. HTTP/Keychain/Tailscale
  acceptance is not established by offline helper/codec evidence.
  Start from **Settings → VoiceServer → Set Up VoiceServer…**, choose access
  explicitly and generate a Keychain key. Verify 80%, 100% and 200% Settings
  sizing; disabled-by-default
  behavior, startup/wake, manual Stop and app Quit. Check first spoken audio and
  sustained playback separately, for idle/same-app warm reuse and cross-app reload.
  Use the [API guide](../VoiceRelay/docs/VOICESERVER.md) for supported fields and limits.

## Chapters and show notes

Use newly prepared synthetic sources, not completed personal recordings. These
checks are separate from compilation/container roundtrip fixtures. See
[format support and limits](CHAPTERS_AND_NOTES.md).

| ID | Check | Expected |
| --- | --- | --- |
| CN01 | Publish a new VoiceRelay article with section headings; open its episode in Overcast on iOS | Chapter titles appear in the player's chapter list; tapping seeks to the corresponding spoken heading, including after the opening narration |
| CN02 | Export a Libro book with nested authored contents to M4B and MP3; inspect in compatible players | Main chapter structure, rather than every nested heading; names and seeks match the work; artwork remains present |
| CN03 | Enable Generate brief summaries for a short source with Apple Intelligence available, then test unavailable/disabled and oversized sources | Short on-device summary is at most 50 words in 1-3 sentences and is not spoken; skipped summaries do not prevent export; assess factual quality separately |
| CN04 | Use source links and a PDF with bookmarks, then pause/resume work | Safe URLs appear as bulleted links in podcast notes; existing metadata survives recovery; unresolved PDF bookmarks are omitted or page-level as documented |

Existing completed/remote media must remain unchanged. Do not replace an app
bundle already under testing. Keep source documents, private URLs and generated
notes out of shared reports.

## Reporting results

Report IDs as **Pass / Fail / N/A** (for example `L10 Fail`, `V12 Pass`, `D02 N/A`).
For a failure include the app/build, input type or private alias, action, visible
error and whether memory belonged to the app or helper. A screenshot or sanitized
log excerpt is enough; keep documents, private URLs and credentials private.

Listening pages from completed comparison rounds remain with the original
repository archive. The new checkout retains their accepted decisions and test
corpora; it does not copy generated development reports or build state.
