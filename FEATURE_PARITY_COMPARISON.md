# Doughy Feature Parity: iOS, Android, Phone, and Tablet

Verified against the current iOS and Android sources on 2026-07-14. “Phone” and “tablet” refer
to the adaptive app surfaces, not separate binaries.

## Current Matrix

| Capability | iPhone | iPad | Android phone | Android tablet | Status |
|---|---:|---:|---:|---:|---|
| Browse, search, group, reorder, edit, copy, share, and delete recipes | Yes | Yes | Yes | Yes | Parity |
| Native compact or multi-pane library layout | Yes | Yes | Yes | Yes | Parity |
| Create/edit by percentage or weight, including preferments and instructions | Yes | Yes | Yes | Yes | Parity |
| Ingredient suggestions and conversion hints | Yes | Yes | Yes | Yes | Functionally aligned; automated edge-case coverage still differs |
| Collection color, built-in icon, and custom emoji | Yes | Yes | Yes | Yes | Parity; emoji keys use the shared `emoji:<grapheme>` contract |
| Bake-session scaling, adjustments, history, and Set as Default | Yes | Yes | Yes | Yes | Parity |
| Tap a convertible ingredient to cycle display units | Yes | Yes | Yes | Yes | Parity; phone and tablet now use the same density-driven cycle |
| Tablet ingredient peek and synchronized main/peek values | N/A | Yes | N/A | Yes | Parity |
| `.doughy` import/export and Android/iOS round trips | Yes | Yes | Yes | Yes | Parity |
| Manual library backup and restore | Yes | Yes | Yes | Yes | Parity; Android now rejects trailing/corrupt JSON and preserves `exportedAt` |
| Open recent recipes from OS launcher/quick actions | Yes | Yes | Yes | Yes | Platform-equivalent |
| Share a saved recipe from an OS-routed action | Yes | Yes | Yes | Yes | Android action now opens the real system share sheet |
| Photo/camera recipe scanner | Yes | Yes | Deferred | Deferred | Intentionally excluded until an Android test device is available |
| Automatic cloud continuity between devices | iCloud | iCloud | No | No | Remaining Android gap |
| Assistant-level typed app functions | App Intents | App Intents | Not shipped | Not shipped | Remaining Android platform gap |

## Gaps Closed in This Pass

1. **Unit cycling on all four surfaces.** The shared iOS cycling rules now power the iPad bake
   session as well as iPhone. Android phone and tablet use the same density-aware unit sequence,
   including synchronized values in the tablet ingredient peek sheet.
2. **Android tablet library search.** The tablet library pane now reuses the phone search behavior,
   filters off the main thread, keeps the selected detail stable, and disables reorder while a
   filter is active.
3. **Consistent Android adaptive breakpoints.** Home, create, and settings now share compact,
   medium, expanded, and extra-wide window-size rules instead of mixing width, height, and
   `smallestScreenWidthDp` checks.
4. **Create-flow conversion parity.** Android Settings ingredients feed suggestion chips,
   Count/Eggs is available as an extra-ingredient unit, known egg counts offer the configured
   weight conversion, Reset All clears scan-learned decisions, and locale defaults are directly
   testable.
5. **Cross-platform collection emoji.** Android can validate one emoji grapheme, apply it as a
   collection avatar, remember recent choices, and preserve the iOS-compatible key through
   `.doughy` export/import.
6. **Safer Android backup restore.** Backup parsing is strict, rejects trailing garbage, validates
   the timestamp, and round-trips the original `exportedAt` value.
7. **No dead Android scan share targets.** `image/*` is no longer advertised while scanning is
   deferred. Unsupported shared text is consumed with an explanation instead of leaving the create
   flow waiting forever; shared recipe URLs remain supported.
8. **Honest Android OS integration.** The normal saved-recipe share action invokes Android's share
   sheet. The manifest no longer advertises a placeholder AppFunctions service that cannot run.

## Remaining Gaps and Proposed Completion

### Android cloud continuity

Use Google Drive's hidden `appDataFolder`, not a user-visible backup file, with the narrow
`drive.appdata` OAuth scope. The sync record should use stable recipe identifiers, update times,
and tombstones so edits and deletions merge deterministically instead of replacing the whole
library. Keep manual backup/restore as an independent recovery path.

This cannot be completed or exercised from source alone. It needs a Google Cloud OAuth client for
`org.allysonu.doughy`, the signing certificate fingerprints for the build variants that will sync,
and a two-device test account. Until those values exist, the app should not show a cloud-sync toggle
or request a broad Drive permission.

### Android AppFunctions

Keep launcher shortcuts and explicit Android intents as the production path. Add the real
`androidx.appfunctions` service in a dedicated preview/toolchain branch once Doughy can move to
compile SDK 37 and Android Gradle Plugin 9.1 or newer, then validate discovery and invocation on an
Android 16+ device enrolled in the Gemini integration preview. Do not restore the old placeholder
service: a declared service that does not implement the framework contract creates false parity.

### Android scanner

Deliberately deferred at the owner's request until an Android device is available. The app does not
advertise the unavailable image-share entry point in the meantime.

## Verification

- iOS generic simulator build passes with the shared unit-cycle implementation.
- Android debug Kotlin compilation, all debug unit tests, and Android UI-test Kotlin compilation
  pass after the parity changes.
- Android tests cover strict backup parsing and custom emoji `.doughy` round trips.

System share sheets, emoji keyboards, two-device cloud sync, and assistant surfaces remain manual
test targets because they cross the application process or require external accounts/devices.
