# Changelog

All notable changes to Switch Fiber Tech are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.0.5+101] - 2026-12-30

### Added
- Offline status banner and tappable Pending Sync Queue sheet with live queue counts, relative last-synced timestamps, and manual Sync Now trigger.
- Cabinet-filtered NAP selector, free-port capacity badges on nearest-NAP chips, and GPS Locate Me refresh on Completion Reports.

### Changed
- Enforced SHA-256 TLS certificate pinning parity on the PowerSync Gateway HTTP client.
- Precomputed `O(1)` NAP port occupancy index, removed Base64 round-trips during camera capture, memoized `PhotoCaptureTile` bytes/EXIF, and preserved tab state via lazy `IndexedStack`.

### Fixed
- Cleaned orphaned `pending_attachments` on permanent `4xx` sync errors, prevented foreground/WorkManager upload races, and preserved `assignedTeamId` and `modifiedBy` during photo offload.

## [1.0.5+100] - 2026-12-22

### Added
- Offline nearest LCP/NAP finder for field installations.

### Changed
- Updated status pills to orange and red, showed full subscriber addresses, standardized Job Order labels, updated onsite remarks handling, and stopped writing `JO-` prefixes into `AccountNo`.
- Kept the TestFlight and Play Closed Testing version at `1.0.5` and bumped `pubspec.yaml` to `1.0.5+100` (CI build `163` on Release run #63).

### Fixed
- Stopped repeated session-expired popups after login.
- Added `NSMotionUsageDescription` in `Info.plist` for App Store Connect validation (`ITMS-90683`).
- Called `Tracelet.ready` before checking GPS provider state.

## [1.0.5+99] - 2026-12-20

### Changed
- Replaced `geolocator` with `tracelet` for background, closed-app, and reboot technician GPS tracking with circular geofences, OEM battery guidance, and prominent location disclosure.
- Restored Android foreground location permissions (`FOREGROUND_SERVICE_LOCATION`) and updated CI workflows (`release.yml` and `deploy-testflight.yml`) to read the shared version from `pubspec.yaml`.

## [1.0.4+98] - 2026-12-19

### Changed
- **Android GPS Foreground-Only Mode.** Disabled `FOREGROUND_SERVICE_LOCATION` (plus the app-level `FOREGROUND_SERVICE` and `POST_NOTIFICATIONS` entries) in `AndroidManifest.xml` and removed `foregroundNotificationConfig` from `AndroidSettings` in `GpsTrackingService` so GPS tracking runs while the app is open without starting an Android foreground service. This unblocks Google Play Closed Testing (`alpha`) uploads until we submit the Play Console Foreground Service declaration and demo video.

## [1.0.4+97] - 2026-12-18

### Changed
- **Keep Test Version on `1.0.4`.** Cancelled the `1.0.8` tag run and returned `pubspec.yaml` to `1.0.4+97` (bumping only the build number) so TestFlight stays in active testing without triggering a new Beta App Review before production. Carries forward all code and test fixes from `1.0.5` through `1.0.8`.

## [1.0.8] - 2026-12-18

### Added
- **Application Front of House Photo Fallback.** Expanded JO and SO list cards now pull the subscriber's Front of House photo from their linked Application when missing on the order, supporting both canonical `applicationid` and short numeric IDs, Google Drive direct links, remote JO lookup for SOs, and offline disk caching.

### Fixed
- **Safe Best-Effort Photo Reads & CI Stability.** Skipped clearing active session tokens if a fallback Application lookup returns `401`, and replaced fixed async SQLite delays after inserts in `test/lcp_nap_location_mapping_test.dart` with polling so CI builds do not flake on slow runners.

## [1.0.7] - 2026-12-18

### Changed
- **Job Order Blank ONT Model Default.** Cleared the hardcoded `Huawei 5v5` default ONT model in Job Order completion reports so technicians explicitly choose the installed modem model (VLAN `1000` kept pending confirmation).
- **Pullout Remarks Preservation & CI Stability.** Preserves legacy `pulloutRemarks` when prefilling Technician / Pullout Remarks and avoids duplicate TestFlight runs on tags.

## [1.0.6] - 2026-12-18

### Changed
- **Service Order Pullout Workflow & Unified Remarks.** Auto-selects `Pullout` Repair Category from Concern when unset, replaces Consumed Materials with Retrieved Materials (`Pullout Modem Model`, scannable `Pullout Modem Serial Number`, optional `Pullout CPE Serial Number`), restricts Pullout proof photos to `Before`, `After`, and `Modem`, and merges Pullout/Technician remarks into a single `'Technician / Pullout Remarks'` field (waiving `Connection Remarks` on Pullout).
- **Job Order Plant Defaults, Photos & Usage Type.** Leaves LCP Cabinet and NAP Port blank by default so technicians select actual plant values, removes the redundant `Speed Test` photo slot from Job Order completion reports, and adds the `Usage Type` selector (`Regular Browsing`, `Business`, `Gaming`, `Streaming`) with draft persistence and detail display.

## [1.0.5] - 2026-12-17

### Added
- **Inventory Management v2 (`My Van Stock`) & Order Material Deduction.** Added PowerSync v17 synced van balances, serialized ONT tracking, borrowed tools, SKU material pickers with dual-unit conversion on Job Order and Service Order completion reports, and automatic deduction/reversal syncing via `/api/powersync/upload`.
- **Materials Transfer Form (MTF) Custody Workflow.** Added `team_transfer_forms` and `team_transfer_form_items` PowerSync streams, pending MTF banner in My Van Stock, and digital `SignaturePad` receipt sign-off with idempotent gateway acknowledgment.
- **Technician GPS Tracking & Rescheduled Queue Updates.** Added adaptive background/foreground GPS location tracking with offline queue storage (`GpsTrackingService`), battery/telemetry reporting, Settings status controls, and refined Rescheduled order queue handling.

## [1.0.4] - 2026-12-13

### Added
- **PowerSync v11 & RS256 Gateway Integration (Dual-Mode).** Connects to self-hosted PowerSync streaming and authenticated Gateway uploads when `POWERSYNC_ENDPOINT` and `POWERSYNC_GATEWAY_URL` are supplied via `--dart-define`, while remaining in local-only REST fallback mode when unset.
- **Job & Service Order Work Timing Controls.** Start, Finish/Stop, and restartable work timing with pre-Start editing lock, single-active-order enforcement, and a local technician timing history log.
- **Service Order Visual Parity & 4-Slot Photo Gallery.** `GetServiceOrderImage` gallery viewer, multipart photo uploads across all repair slots, and structured repair completion reporting.
- **PowerSync v12 & v13 Schema, On-Demand History & Hardened Gateway.** Canonical `item_name_1..10` / `item_quantity_1..10` columns with v13 MSSQL-aligned types, offline SQL-joinable local lookup tables synced via `GET /api/sync/lookups` (`ETag`), on-demand history streams, coalesced multipart PATCH uploads, conflict & `403 NOT_ASSIGNED` handling, `429` login rate-limit backoff, photo compression, and periodic/one-off background sync (`workmanager`).
- **Service Order Parity with Job Order Rules.** Added Start/Finish timing locks across Repair cards, map pins, alerts, and details; grouped active tickets under a *Scheduled* header with *Rescheduled* tickets at the bottom; added a *Show finished service orders* toggle switching to the searchable/filterable read-only history view; and added the in-ticket *Workflow & Status* change sheet (`Scheduled` / `In Progress` / `Rescheduled` + reasons) with view-only banners for Rescheduled and Finished tickets.
- **Settings Developer Section.** Added a Developer section in Settings with links to Genexis (`genexis.dev`) and Harmony IT Consultancy (`harmonyitc.dev`).
- **Staging Environment Banner & Server Indicators.** Added a persistent top warning strip across all routes, an amber Login server pill, and Settings diagnostics whenever connected to a non-production API or PowerSync host (or forced via `APP_ENV`), staying hidden in production and REST-only production builds.
- **Staging/Live Environment Switcher on Login.** Added a Staging/Live server toggle on the Login screen persisted in SQLite (`app_preferences`), wired to Staging and Live API/PowerSync CI `--dart-define` values.
- **PowerSync v14 Teams & WorkAssignments.** Added synced `teams`, `team_members`, and `work_assignments` tables, `assigned_team_id` on Job Orders and Service Orders, local `users` lookup sync (without passwords), team/co-assignee badges and Direct/Team filter chips on lists, *Assigned To* sections with active teammates on detail screens, team membership display on the technician profile, and team-aware edit/sync compatibility.
- **LCP-NAP-PORT Availability & Occupied-Port Disabling.** Added local `used_ports` lookup sync (including targeted `?tables=used_ports` refresh with a separate ETag), online-first gateway checks (`/api/ports/availability` and `/api/ports/check`) with automatic SQLite offline fallback, disabled *In Use* occupied ports with availability counts on Job Order and Service Order pickers, invalid-port reset on LCP/NAP changes, and pre-submit validation without blocking unrelated repair updates.
- **Work Clocks v2 & PowerSync v15 Offline Timing.** Migrated Job Order and Service Order Start/Finish/Stop clocks, live timers, and session history from legacy timing endpoints to synced PowerSync v15 `work_clock_sessions` and `/api/v2/WorkClocks` gateway endpoints (unified UTC clocks, team concurrency without blocking teammates, multi-session history, stop modal with `pauseReason` chips and `stopNotes`, non-destructive `CANCELLED` voiding, shared `WorkClockCard`, upgraded *My Clock History* screen, and coalesced `/api/powersync/upload` sync with non-blocking `409`/`403` conflict logging without mutating order timestamps).
- **Post-Start Rescheduled & Failed Actions + Per-Order Clock History.** Added Rescheduled and Failed actions after starting a Job Order or Service Order (closing active work clocks with matching pause reasons), and made tapping order clock records open a per-order session history sheet with cumulative time consumed.
- **List Dropdown Reference Photos & SO RADIUS Username.** Displayed Land Mark and Front of House photos inside Job Order and Service Order list dropdowns, removed the Service Order RADIUS PPPoE connection toggle, and added copyable RADIUS username display.

### Changed
- **Android Google Play Release Hardening.** Added Android 12+ backup/transfer exclusion rules (`backup_rules.xml`, `data_extraction_rules.xml`), dark-mode Android 12+ splash style (`values-night-v31`), optional camera/GPS `<uses-feature>` declarations, explicit `SYMBOL_TABLE` native debug symbol config, Play Store `whatsnew-en-US` release notes, and named CI uploads in `release.yml` and `deploy-internal.yml`.
- **Service Order Timing & Queue Grouping.** Standardized Service Order end-timing button label from *Stop* to *Finish* for parity with Job Orders, and grouped *Rescheduled* Job Orders and Service Orders under a bottom *Rescheduled* section.
- **Offline Sign-Out Guard.** Blocked signing out from Settings and the initial sync screen while local edits (`ps_crud`) or queued photos (`pending_attachments`) have not synced yet.
- **JO & SO Completion Rules, SO Photos & Conditional Sections.** Removed Signed Contract upload from Job Order completion reports; required all mandatory JO/SO completion fields before completing; updated Service Order photos to Before Repair, After Repair, Modem Setup, and optional Speed Test (`image4`); gated Plant/Plan Reassignment to *Transfer LCP/NAP*, Hardware Swap to *Change Modem*, and Pullout fields to *Pullout*; and kept LCP/NAP creation photo-optional while requiring all 3 site photos on updates.
- **JO Port Label & Speed Test Photos, SO Status Sheet & Retain Fields.** Added required *Port Label* and optional multipart *Speed Test* photos to Job Order completion reports and galleries; updated the Service Order Rescheduled/Failed sheet to capture *Who Visited* and free-text *Onsite Remarks* only; separated *Concern* into a read-only field from *Repair Category*; removed redundant *Visit Status* chips from Service Order details; and surfaced *New LCP / NAP / Port* and *New Modem Details* when *Repair Category* is *Retain*.

### Fixed
- **Fresh-Install Sync Deadlock & Work Timing Reliability.** Cleared stale keychain credentials on fresh installs so first-launch sync works without re-login, hardened single-active-order start locking across hidden/rescheduled jobs, and added synced start/end timestamp fallback in order timing history.
- **Android AGP 9 WorkManager Build.** Upgraded `workmanager` to `^0.10.10` (`workmanager_android 0.10.9`) to fix Kotlin compilation under AGP 9 with `android.builtInKotlin=false` and improve Android 16 background isolate reliability.
- **Terminal Ghost Start Locks & Active Order Banner.** Tightened `ServiceOrderDto.isOpen` and active Repairs filtering so completed/cancelled history rows cannot silently hide `Start` buttons, excluded site-exception Job Orders (`Rescheduled`/`Failed`) from holding active locks, and added a persistent active-order banner with one-tap *Finish* across Job Orders and Service Orders.
- **iOS TestFlight `BGTaskScheduler` Launch Crash.** Pre-registered `dev.genexis.swithfibertech.backgroundSync` and `WorkmanagerPlugin.setPluginRegistrantCallback` during `AppDelegate.didFinishLaunchingWithOptions` (and set `initialDelay: 15m` in `BackgroundSyncService`) so `workmanager_apple` never registers a launch handler after app launch finishes.
- **Signal Skeleton Timer Cleanup & CI Alert Test Stability.** Made the 900 ms initial-load skeleton timer in `JobsSignals` and `LcpNapSignals` cancellable and disposal-aware to prevent post-dispose timer leaks, and replaced hardcoded 50 ms delays in new job and service-order alert tests with deterministic condition polling.
- **Live JO/SO Sync, Multipart Image Hydration, Scroll & Offline Session Fixes.** Enforced technician `assignedEmail` + `Scheduled` queue parity across Job Orders and Service Orders; switched Job Order updates to multipart `FormData` with `GetJobOrderImage`/`GetServiceOrderImage` re-hydration and disk photo offloading so follow-up PUTs never wipe uploaded photos or transparent PNG signatures; omitted non-DateTime `Duration` and blank numeric scalars on Service Order updates to prevent `HTTP 400`; kept zero-photo `SitePhotosCard` loading banners fixed-height with `AutomaticKeepAliveClientMixin` to eliminate scroll snap-back; persisted tokenless legacy `/Users/login` sessions across offline cold starts; and awaited `refreshPendingCount()` on authenticated Job Order cold-start refreshes so offline completions auto-flush immediately.
- **QA Display, Sync Mapping & CI Build Retry Fixes.** Resolved raw numeric `planId` values to readable plan names via `CatalogService`; synced `lcp_id`, `lcpId`, `nap_id`, `portId`, and `vlanId` on job completion; replaced raw filesystem paths in `JobOrderDetailScreen` with a friendly server-photo placeholder; formatted job history dates in local timezone; clamped distances `>= 100 km` to `>99 km` and deduplicated repeated barangay/city labels; filtered legacy numeric `repairCategory` IDs on Service Orders; added explicit `opticalPowerRecorded` tracking so default `-19.5 dBm` doesn't show when unrecorded; and added CI download retries in `release.yml` for transient `sqlite3` `618 jwt:expired` errors.
- **Cross-Account Job Isolation, PowerSync Token Guard & Sync Diagnostics.** Scoped open Job Order queues, counters, badges, active timing locks, and repair unsynced counts to the signed-in technician email; rejected and cleared mismatched-user PowerSync/Gateway tokens in `SwitchFiberBackendConnector` and `AuthService` without silent tokenless fallback in Gateway mode; awaited `disconnectAndClear()` on sign-out and account switch (clearing per-user operational local tables while keeping same-user 401 re-auth intact); stopped startup 5x reconnect churn; and surfaced sanitized `Sync Diagnostic` errors in the Me screen.
- **Post-Switch Initial Sync Gate & Switch Credential Isolation.** Added `InitialSyncScreen` right after login or account switch to wait for the first PowerSync checkpoint with live progress, catalog refresh, retry/background escape actions, and a shell background-sync banner; invalidated in-memory `PowerSyncBackendConnector` credentials on logout/switch/reconnect; stopped login-time double-connect isolate churn via `_connectionRequested` and `Zone.root` binding; guarded `AuthSignals.refreshProfile()` and `AuthService.fetchProfile()` with an `_authEpoch` check so late responses cannot overwrite a switched account; suppressed initial-sync phantom alerts; and stabilized `powersync_account_isolation_test.dart` unsynced snapshot polling on CI.
- **Session-Wide Scheduled & Rescheduled Stream Sync.** Subscribed `assigned_job_orders_history` and `assigned_service_orders_history` automatically on `initialize()`, `connectIfConfigured()`, and `reconnect()` (preserving full cache TTL when opening/closing history views and waiting for all assigned streams in `isStatusSynced()` / `waitForFirstSync()`) so both `Scheduled` and `Rescheduled` dispatches sync live without refreshing or toggling *Show done jobs*.
- **View-Only Order Locks & Logout PII Cleanup.** Locked editing, work timing, status changes, completion reports, RADIUS toggles, navigation, calling/SMS, and copy actions on rescheduled, completed, and unstarted Job Orders and Service Orders (with top read-only notices and in-app cloud photo viewing); cleared saved report drafts on completion or reschedule; and wiped static subscriber caches, saved drafts, cached remote site photos, and local proof photos on sign-out or account switch.
- **Pre-Start Address, Phone & Email Privacy Lock.** Hid subscriber street address, primary/alternate phone numbers, email, and landmarks across Job Order and Service Order cards, detail screens, map popups, history tiles, and dispatch alerts until the record is actively started, while keeping Barangay headers visible.
- **CI Image Test Stability.** Replaced the fixed 250 ms wait in `lcp_nap_images_test.dart` with bounded polling inside `runAsync` so CI Android/iOS test gates do not flake.
- **PowerSync v13 & Hardened Gateway Compatibility.** Enabled gzip lookup sync (`Accept-Encoding: gzip` with auto-decompression and `ETag`/`304`), prioritized dynamic `powersync.endpoint` from login and refresh responses, added single-flight proactive `< 15 min` token refresh, preserved local SQLite across offline `401` cold restarts, hardened timing order ID validation and `400`/`403 NOT_ASSIGNED`/`404` handling without logout, prevented duplicate gateway login calls on `502`/`503`/`429`, completed coalesced `ps_crud` batches before standalone attachments, and restored on-demand 15-minute TTL history stream subscriptions.
- **Report Port Locking, Post-Save Job List Visibility & Finish-Before-Complete Gate.** Included locally saved Job Order and Service Order ports in availability checks so already-used ports stay disabled on subsequent reports, kept the Job Orders list visible right after saving a completion report without requiring manual refresh, and gated Job Order *Complete* until both the completion report is saved and work timing is finished before moving the job to History.

## [1.0.3] - 2026-11-07

### Added
- **LCP NAP Create, Edit & Calm Utility UX Polish.** Bottom floating *+ Add* pill on Plant lists, searchable LCP cabinet picker sheet, create new LCP NAP site / edit site details support, and three standalone Calm Utility photo proof cards on NAP detail screens.
- **High-Resolution Google Street & Hybrid Map Tiles (Zoom 22).** Upgraded Plant and Job map layers to crisp Google street and satellite hybrid tiles supporting zoom up to level 22 for exact pole-level GPS pinning.
- **LCP NAP Image & GPS Auto-Sync (Online & Offline Queue).** Offline NAP site photo uploads, single-photo `0`-byte deletions, and GPS coordinate updates now queue locally (`is_synced = 0`) and automatically push to `PUT /api/LCPNapLocations/{id}` on network reconnect, app resume, or background sync; remote photo and GPS updates by other technicians automatically invalidate in-memory cache and refresh live without restarting the app.
- **Job Order Photo Proofs & Multipart Upload.** View remote site photos and upload installation photo proofs (NAP reading, ONT reading, installation setup, speed test, house front, signed contract, port label) via multipart API.
- **LCP NAP Location Mapping.** Current GPS lock, interactive map pin picker sheet, and coordinate update API integration.
- **LCP NAP Photo Capture & Upload.** Site enclosure and reading photo proofs with camera capture, photo clearance, and multipart upload.
- **Apple App Store Production Package.** Full App Store Connect metadata pack, reviewer credentials, support URLs, and Guideline 2.1 compliance guide.
- **iOS TestFlight Automated CI/CD.** Ephemeral keychain, automated certificate and profile signing, and TestFlight deployment via `release.yml` and `./scripts/deploy.sh`.
- **Dynamic Materials Picker.** Searchable inventory materials selector and usage counter on job order reports.
- **Repairs tab.** Service orders (trouble tickets) are pulled from the API,
  persisted in their own Drift table, and completed offline: hardware swap or
  pullout, materials consumed, three photo proofs plus house front, and a
  subscriber sign-off. A dedicated sync worker replays repair edits.
- **Today home.** The Today tab replaces the scheduled list: a glance panel
  with the date and job count, the nearest job lifted with one red
  *Navigate* verb, status rail rows, and done jobs behind a toggle. No app
  bar.
- **Uniform job cards** with *Navigate*, *Call* and *SMS* on every card, a
  ticket (id) line, icon-led address, plan, phone and email lines, and a
  *Copy contact* button. Phone and SMS open the native dialler and messaging
  app.
- **Completion report as five numbered steps**: optical reading, hardware and
  port with NAP port tiles, photo proofs, remarks, and customer sign-off.
  *Save* names exactly what is still missing.
- **Serial barcode scanner** on the hardware step and the repair form, tuned
  for Code 128, Code 39, QR, Data Matrix and EAN serial labels, with a torch
  toggle.
- **Materials used (bill of materials).** Drop cable, SC/APC fast connectors
  and S-clamps are captured on the report, shown on the job detail, and
  round-tripped through the job order's item name and quantity fields.
- **Map view for jobs** with a list / map toggle and navigation to the
  nearest NAP pole.
- **NAP catalog selection and map place search** on the plant screens.
- **Catalogs.** Plans, router models, NAPs and ports are fetched from the API,
  with bundled fallback plans for offline first launch.
- **Sync error log** in the Me tab: every refused push is stored with its
  status, the server's message and the exact request body so it can be
  handed to the backend team.
- **Force Full Sync** in the Me tab, gated behind the technician's password:
  pushes what is pending, then replaces the local cache with the server's
  copy.
- **Subscriber disconnections tool**: look up a RADIUS subscriber session and
  connect or disconnect it.
- **GPS status badge** on photo capture, with EXIF GPS tags written into each
  JPEG and no fallback coordinate spoofing.
- **Photo file store.** Photo proofs and signatures are saved as files in the
  app documents directory instead of inside SQLite rows, which kept large
  reports under Android's cursor window limit.
- Phone-width layout regression tests at 100 %, 130 % and 200 % text scale,
  and a guard test that keeps raw font sizes and undersized tap targets out
  of widgets.

### Changed
- **Calm Utility design system.** Bundled Barlow, Barlow Semi Condensed and
  JetBrains Mono; warm paper and ink colour tokens; hairline surfaces with no
  shadows; one red action per screen; status as a 4 px rail plus one word;
  native platform transitions. Tabs renamed to Today, Repairs, Plant, Tools
  and Me.
- Job detail rebuilt read-first: header with *Navigate* and *Call*, a
  monospace plant line, one sticky verb, and history last.
- Plant screen shows cabinets as flat rows with a text-only *List | Map*
  switch and plain tool rows.
- Done-jobs header compacted to one counts line and filter buttons that open
  sheets; the *This month* range was removed.
- Job pulls are scoped to the technician's email through the
  `status-assigned` endpoint and nothing is pulled until the email is known.
- A finished job now goes straight from Scheduled to Completed when its
  report is submitted; Activated is treated as finished as well.
- Directions open Google Maps or the phone's default map app instead of the
  browser.
- Job order updates replay the full record with only the technician's edits
  applied, matching the API's required-field list, and send placeholder
  image URLs until the backend accepts uploads (its image columns are capped
  at 255 characters).
- All text routes through the theme's text roles with a 13 px floor; icons
  meet minimum sizes and tap targets are at least 48 dp.
- Removed all bundled dummy data; every screen reads from the live API or the
  local cache.

### Fixed
- HTTP 400 that blocked every job completion.
- Version 9 database migration crashing phones upgrading from below
  version 8.
- Repairs detail crash on a blank router model; its header rows now wrap.
- Other technicians' jobs appearing on a phone after sign-in, caused by an
  unscoped pull that outlived the scoped one.
- Signature pad losing strokes to the page scroll.
- Overflows at large text sizes in the LCP/NAP toolbar, NAP detail header,
  plant map overlays, service order cards, toolkit screens, and header and
  badge rows.
- Site map preview stealing the page scroll on NAP detail.
- Image memory use on the detail gallery, by bounding decoded image width.

## [1.0.0] - 2026-09-02

First production release for Switch Fiber field technicians.

### Added
- Technician sign-in against the Switch Fiber API with a persisted session.
- Scheduled work-order queue with search; tapping a ticket opens its details.
- Two-stage workflow: a job is Scheduled, then marked Activated (with
  confirmation) from its details or by submitting a completion report.
  Activation records the technician's email and install date.
- My Job History: the technician's activated jobs, view-only, with date range,
  area and text filters and weekly / monthly counts.
- Work-order detail screen: workflow stepper, subscriber and location details,
  plant and hardware allocation, optical power reading, on-site records, and
  external navigation to Google Maps, Waze, or Apple Maps.
- On-site completion report with optical power gauge, ONT details, seven
  photo proofs captured from the camera or gallery, and a drawn subscriber
  signature. Photos are compressed on the phone and shown in a zoomable
  gallery on the detail screen.
- LCP/NAP plant records with a clustered map view, satellite layer, cabinet
  grouping, filters, and offline tile cache.
- Technician toolkit: optical budget calculator, drop cable estimator, fiber
  color code reference, network diagnostic pings, and a field troubleshooting
  guide.
- Offline-first storage in SQLite (Drift) with a background sync queue for
  edits made without a connection.
- Certificate-pinned HTTPS client, configurable API base URL, dark mode.
- CI workflow (analyze, format, test, debug APK) and a tag-driven release
  workflow that builds a signed App Bundle and APK.

### Security
- The API server's self-signed certificate is pinned by SHA-256 fingerprint.
- Session data is stored in the platform keychain / keystore; sensitive profile
  fields returned by the API are never persisted.

[Unreleased]: https://github.com/bluegene37/switchfiber_tech/compare/v1.0.3...HEAD
[1.0.3]: https://github.com/bluegene37/switchfiber_tech/compare/v1.0.0...v1.0.3
[1.0.0]: https://github.com/bluegene37/switchfiber_tech/commits/v1.0.0
