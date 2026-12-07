# Supabase authentication and administrator handover

## Current implementation audit (2026-11-15)

The active Flutter application now uses Supabase as its only runtime backend:

- `main.dart` initializes Supabase; Firebase initialization and Firebase service/config files are absent from the active source tree.
- `AppProvider` uses Supabase Auth sessions, trusted role RPCs, and Supabase CRUD.
- Email/password login is provided by Supabase Auth.
- The application uses the public publishable key only; no service-role key is embedded in the client.
- The connected project has RLS policies on the operational tables. Direct operational writes are restricted to `primary_admin` / `admin`; ordinary provisioned users submit approval requests.
- The Auth account `baselformobile@gmail.com` is assigned `primary_admin` in `private.admin_assignments`. The role RPC and administrator check were tested using that Auth UID.
- An unassigned authenticated test identity receives no application role, no admin permission, and no rows from protected operational/pending-request queries.

## Remaining application verification

- Latest completed all-platform CI run: [Flutter validation #201](https://github.com/ibrahemsy/asset-flow-flutter/actions/runs/43746243103), completed successfully on commit `a0d7b0d48c07ce3dd0d066950a32bbb4e82ce529`.
- Static analysis, unit/widget tests, Web release build, Android APK release build, unsigned iOS release build, and all four artifact uploads passed in run #201.
- Artifacts from run #201: `asset-flow-web`, `asset-flow-android-apk`, `asset-flow-ios-unsigned-app`, and `asset-flow-ios-project`. Android is debug-signed for CI only; iOS is unsigned. Neither is a production store release.
- The repository still generates the iOS/Xcode scaffolding inside the macOS CI job rather than committing it to the Flutter source tree. The iOS job now builds and uploads an unsigned app bundle and generated Xcode project.
- Android release currently uses debug signing for CI validation only. A production Android keystore and protected CI secrets are still required before distribution.
- A real interactive sign-in with the administrator's password has not been performed from a browser or physical phone in this session.
- USB keyboard-wedge and camera barcode flows still require physical-device/browser testing.
- The switch register CRUD workflow is wired through AppProvider and SupabaseService. Switches and their port mappings are fetched from the relational `network_switch_ports` table; saving a switch and its ports uses one PostgreSQL RPC transaction. Port rows can reference registered inventory devices by `device_id`.
- The RPC validates administrator authorization, switch port bounds, duplicate port numbers, registered device references, and duplicate device assignments. It runs as SECURITY INVOKER so the caller's RLS policies remain in force.
- Realtime subscriptions are not implemented; the current app refreshes data through its load/reload flow.
- Google Sheets export is intentionally disabled until a separate Google OAuth integration is configured.
- USB keyboard-wedge barcode readers and the camera scanner UI are implemented; hardware/browser acceptance testing is still outstanding.

## Switch registry implementation

- `public.network_switches` stores each switch once; a unique case-insensitive index protects non-empty switch numbers.
- `public.network_switch_ports` stores each port independently, with a foreign key to the switch and an optional foreign key to `public.devices`.
- Unique constraints prevent duplicate port numbers on a switch and prevent assigning one device to multiple ports.
- `public.save_network_switch_with_ports(jsonb,jsonb)` saves the switch and complete port list atomically. It is SECURITY INVOKER, checks `auth.uid()` and `public.is_app_admin()`, and relies on table RLS policies for actual writes.
- The app uses the same RPC when an administrator approves a pending switch-save request.
- Switch deletion cascades to its port records.

## Handover lifecycle

- The current administrator can now use the Administration screen to enter the proposed administrator email and choose the destination Supabase Project Ref. The app calls `public.request_admin_handover`; the database verifies the caller is an administrator, validates the 20-character project ref, links the proposed manager to an existing `auth.users` row when available (otherwise stores the nominee email for later acceptance), prevents duplicate active requests, and records the destination in the private handover table. The nominee email can be recorded before the nominee has an Auth identity in the source project; identity linking and acceptance must be completed before cutover.
- The current administrator's submission is recorded as approval of the proposed destination/request; the new administrator must separately accept before the transfer workflow proceeds.
- Generate a transfer manifest containing schemas, tables, constraints, indexes, views, functions, triggers, extensions, grants, RLS policies, counts and checksums.
- Transfer schema and data while preserving primary keys and relationships; verify counts and checksums before cutover.
- Transfer Storage buckets and objects separately if present.
- Handle Auth identities using a supported Supabase migration or re-invitation/reset flow. Never copy password hashes, refresh tokens, service-role keys, or secrets through application code.
- Reconfigure Edge Function secrets and OAuth providers separately in the target project.
- Run smoke tests for login, role checks, RLS, CRUD, audit trail, exports and barcode workflows.
- Only after both parties approve the verified cutover, make the new administrator primary and revoke the old administrator's application role. Do not delete the source project as part of the automated workflow.

## Current source-project audit snapshot

- Supabase project ref: `cqqibuobtfgoxavskrjp`.
- The operational tables currently contain zero rows; no legacy asset/custody data has been migrated into this project.
- `baselformobile@gmail.com` is the active `primary_admin` assignment.
- The requested proposed administrator `ferasnatof@gmail.com` was not found in Auth during the latest check.
- The handover metadata tables are internal to the non-exposed `private` schema.
- No target Supabase project has been identified or verified, so a real project/database handover has not been executed.

These are point-in-time findings and must be rechecked immediately before a real transfer.

## Important boundaries

The handover preparation migration adds only internal metadata tables under the non-exposed `private` schema. It does **not** transfer ownership, data, Auth users, Storage objects, secrets, or project billing. The new administrator's Auth account and target project must be verified before any transfer. No administrator has been removed or replaced.


## Current administrator destination selection UI (2026-11-15)

- Added to the manager-only Administration screen.
- Required fields: new manager email and destination Supabase Project Ref. The nominee does not need to exist in source Auth at request-creation time; identity linking/acceptance is a later step.
- The database RPC is callable by authenticated users only, but internally rejects anyone who is not the current application administrator.
- The private helper is SECURITY DEFINER with an empty search_path; the exposed public wrapper is SECURITY INVOKER. No service-role key or destination credentials are requested in Flutter.
- The app displays the generated request UUID and makes clear that the request does not start data copy or revoke the source manager.
- Actual cross-project schema/data/Auth/Storage migration still requires a trusted server-side migration runner with separately provisioned credentials and a verified destination. Do not ask users to paste service-role keys into the app or chat.


## Latest database maintenance (2026-11-15)

- Added and applied migration `20261115043000_index_admin_handover_foreign_keys.sql` to cover five foreign keys across private handover/transfer metadata tables.
- The Supabase performance advisor no longer reports unindexed foreign keys; the remaining notices are unused-index INFO notices expected on a newly provisioned/low-traffic project.
- The security advisor reports `auth_leaked_password_protection` as WARN. Enable leaked-password protection in Supabase Dashboard → Authentication → Settings → Password Security before production use.
- The private metadata tables have RLS enabled and no direct client policies; access is intended only through narrowly scoped RPC helpers. Public operational tables have RLS policies.
- Follow-up validation after the index migration is running as [Flutter validation #202](https://github.com/ibrahemsy/asset-flow-flutter/actions/runs/43747864086).


## Nominated administrator acceptance implementation (2026-12-07)

Draft PR #5 adds the missing nominee-side acknowledgement step:

- `public.get_my_pending_admin_handover()` returns at most the pending request whose proposed email matches the signed-in Auth JWT email.
- `public.accept_admin_handover(uuid)` locks the matching pending request and records the accepting Auth UID, timestamp, and `approved` status.
- The dashboard displays a confirmation card only when the authenticated account has a matching pending nomination.
- The RPCs use SECURITY DEFINER with an empty search path, explicit fully qualified table references, and execution grants limited to authenticated users.
- Four unit tests cover valid response parsing, no pending nomination, unexpected RPC response, and malformed request identity.

**Acceptance is not cutover.** It does not change `private.admin_assignments`, copy operational rows, migrate Auth identities or Storage objects, change project ownership, revoke the current administrator, or execute a target-project transfer. Those steps remain separate and must be implemented and verified before production handover.
