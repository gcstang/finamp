# Playstate Sync Plan — marking tracks as played/unplayed on the server

Research + implementation sketch for Finamp's play state on the Jellyfin server
(`MarkPlayedItem` / `MarkUnplayedItem`), plus a manual "mark as unplayed" action.
Written against `mine` @ 1.1.0+204 (11734e7d).

**REVISED 2026-12-16.** The original premise of this doc ("play counts and the played
flag never update on the server") turned out to be **wrong**. While checking what was
playing on the dev Mac, runtime evidence + server source showed the server *already*
marks music as played — eagerly, at playback **start**. The plan below is corrected
accordingly. The original analysis is kept where it still holds (API surface, manual UI).

---

## Background

Finamp reports playback *progress* (`Sessions/Playing`, `.../Progress`, `.../Stopped` —
all implemented in `lib/services/jellyfin_api.dart`) but never play *state*. The code
acknowledges the gap, at `lib/services/playback_history_service.dart:413`:

```dart
await _jellyfinApiHelper.stopPlaybackProgress(previousTrackPlaybackData);
//TODO also mark the track as played in the user data: https://api.jellyfin.org/openapi/api.html#tag/Playstate/operation/MarkPlayedItem
```

### Correction: the server already marks music as played on playback start

Two independent pieces of evidence (2026-12-16):

1. **Server source** (`SessionManager.OnPlaybackStart`, fired for every
   `POST /Sessions/Playing` start report Finamp already sends):

   ```csharp
   data.PlayCount++;
   if (!data.Played || !item.SupportsPositionTicksResume)
       data.LastPlayedDate = DateTime.UtcNow;
   if (item.SupportsPlayedStatus && !item.SupportsPositionTicksResume)
       data.Played = true;
   ```

   `Audio.cs` overrides `SupportsPlayedStatus => true` and does **not** override
   `SupportsPositionTicksResume` (base default `false`) → the condition holds for every
   song → **`Played = true` and `PlayCount++` on every track start**. (Video behaves
   differently: it supports resume, so the server waits for progress past a threshold —
   the same philosophy Finamp's own history heuristic uses.)

2. **Runtime evidence** (dev Mac, Finamp debug build, 2026-12-16): the app's log shows
   "Travelin' Band" (CCR) starting at 13:47:45.975 local, and the server's item response
   fetched moments later carries
   `"PlayCount":1,"LastPlayedDate":"2026-12-16T20:47:46.117Z","Played":true` — the exact
   start second (13:47:46 local = 20:47:46Z; machine is UTC-7). Finamp never called
   `MarkPlayedItem` (confirmed: no such call in the log; the TODO is still in the code).
   A track skipped after ~5 seconds was marked played too.

### So what's the real gap?

Not "nothing syncs" — the server syncs *too eagerly*:

- **Quick skips count as played.** Starting a track and skipping it 5s later marks it
  played and bumps `PlayCount` (verified in the dev Mac's own listening session).
- **No way to fix it from Finamp.** There's no "mark as unplayed" UI anywhere in the app.
- **"Unplayed" filters are polluted** — in Finamp and every other client, since this is
  shared per-user server state.
- The original TODO's "mark as played with a listened-threshold" is now **redundant** —
  the server already did it, earlier than the threshold would allow.

### Verified endpoint semantics (Jellyfin server source, master)

| Endpoint | What it actually does |
|---|---|
| `POST /Users/{userId}/PlayedItems/{itemId}` (MarkPlayedItem) | `item.MarkPlayed(user, datePlayed: null, resetPosition: true)` → guarantees `PlayCount >= 1` (no increment — increment only happens when `datePlayed` is set), sets played state. Idempotent-ish. |
| `DELETE /Users/{userId}/PlayedItems/{itemId}` (MarkUnplayedItem) | `item.MarkUnplayed(user)` → `ResetPlayedState`: **`PlayCount = 0`, `PlaybackPositionTicks = 0`, `LastPlayedDate = null`, `Played = false`**. Full wipe of the user's history for that item. Source comment: intended for a *user manually forcing* something unplayed. |
| `GET /UserItems/{itemId}/UserData` | Returns current `UserItemDataDto`. |
| `POST /UserItems/{itemId}/UserData` (UpdateItemUserData) | `SaveUserData` maps the posted DTO to the entity and marks the row `Modified` — **whole-row overwrite, no merge**. Safe only as read-modify-write: fetch current data, flip `played`, post the full object back. |

Both route families exist (legacy `/Users/{userId}/...` and token-scoped
`/UserPlayedItems/{itemId}` etc., per `PlaystateController.cs` / `UserLibraryController.cs`).
This plan uses the legacy form for consistency with Finamp's favorites code
(`/Users/{userId}/FavoriteItems/{itemId}`, `jellyfin_api.dart:551-570`).

### What exists to reuse

- **`addFavorite` / `removeFavorite`** (`lib/services/jellyfin_api_helper.dart:1018-1047`) —
  the chopper + helper pattern to copy, including the `UserItemDataDto.fromJson` cast.
- **`IsFavorite` provider** (`lib/services/favorite_provider.dart`) — riverpod state with
  the `_changed` / `ref.keepAlive()` pattern for stale queue DTOs.
- **`ToggleFavoriteMenuEntry`** (`lib/menus/components/menuEntries/toggle_favorite_menu_entry.dart`) —
  the menu-entry pattern (`HideableMenuEntry`, offline `Visibility` guard).
- **"Counts as played" heuristic** (`playback_history_service.dart`, `getHistoryGrouped`
  ~line 291): a track counts if played ≥ 30s **or** ≥ 20% of duration.
  `_playedThroughSlack` (line ~318): "played through" = within max(10%, 30s) of the end.
- **Offline gating**: `onTrackChanged` early-returns when `finampSettings.isOffline`.
- `BaseItemDto.finampOffline` (`jellyfin_models.dart:2121`); `BaseItemDto.userData`
  (`jellyfin_models.dart:1733`, type `UserItemDataDto?`).
- `BaseItemId` is an extension type over `String` with a public `.raw` field.

---

## Decision point (before building anything)

**Option A — manual-only (recommended default).** Build the "mark as unplayed" UI
(steps 1, 2, 4). The server's eager marking stays as-is; the user fixes individual
polluted items by hand. Simple, zero extra API traffic, no races. Matches the server's
own intent for `MarkUnplayedItem` (manual forcing).

**Option B — manual UI + auto-unmark of quick skips.** Additionally, on track stop, if the
track was *not* listened to enough (Finamp's 30s/20% rule), surgically flip `played` back
to false via read-modify-write `UpdateItemUserData` (~30 extra lines + one GET per skip).
This makes audio behave like video (mark past a threshold, not at start), but:

- adds an API round-trip on every quick skip (non-trivial in skip-heavy shuffle listening),
- has a race window (another device reporting progress concurrently),
- mutates shared server state on the user's behalf without an explicit ask.

**Do NOT implement auto-unmark via `MarkUnplayedItem`** — it wipes `PlayCount` to 0 and
`LastPlayedDate` to null; one accidental skip would erase a track's entire listen history.
(`UpdateItemUserData`'s whole-row overwrite has the same trap if you post a partial DTO —
always read-modify-write.)

Both options keep the manual UI; Option B is strictly additive on top of it.

---

## Step 1 — API surface (`lib/services/jellyfin_api.dart`)

Modeled on `addFavorite`/`removeFavorite` directly below them. Option B adds the two
UserData methods.

```dart
/// Marks an item as played.
@FactoryConverter(request: JsonConverter.requestFactory, response: JsonConverter.responseFactory<dynamic, dynamic>)
@POST(path: "/Users/{userId}/PlayedItems/{itemId}", optionalBody: true)
Future<dynamic> markItemAsPlayed({
  /// User id.
  @Path() required String userId,

  /// Item id.
  @Path() required BaseItemId itemId,
});

/// Marks an item as unplayed. Resets the user's play history for this item
/// (play count, last played date, playback position) — see ResetPlayedState.
@FactoryConverter(request: JsonConverter.requestFactory, response: JsonConverter.responseFactory<dynamic, dynamic>)
@DELETE(path: "/Users/{userId}/PlayedItems/{itemId}")
Future<dynamic> markItemAsUnplayed({
  /// User id.
  @Path() required String userId,

  /// Item id.
  @Path() required BaseItemId itemId,
});

// Option B only:
/// Gets the current user data for an item.
@FactoryConverter(request: JsonConverter.requestFactory, response: JsonConverter.responseFactory<dynamic, dynamic>)
@GET(path: "/Users/{userId}/Items/{itemId}/UserData")
Future<dynamic> getItemUserData({
  @Path() required String userId,
  @Path() required BaseItemId itemId,
});

/// Overwrites the item's user data with the given object (whole-row overwrite
/// server-side — always fetch first, modify, and post the full object back).
@FactoryConverter(request: JsonConverter.requestFactory, response: JsonConverter.responseFactory<dynamic, dynamic>)
@POST(path: "/Users/{userId}/Items/{itemId}/UserData")
Future<dynamic> updateItemUserData({
  @Path() required String userId,
  @Path() required BaseItemId itemId,
  @Body() required UserItemDataDto userData,
});
```

Note: verify the exact 10.x UserData route paths against the server version in use
before building Option B (master uses `/UserItems/{itemId}/UserData` token-scoped with
legacy `/Users/{userId}/Items/{itemId}/UserData`; the legacy form is used above for
consistency).

Then regenerate: `./flutterw dart run build_runner build --delete-conflicting-outputs`.

## Step 2 — Helper (`lib/services/jellyfin_api_helper.dart`)

Mirror `addFavorite` (line 1018), minus the favorites-download resync:

```dart
Future<UserItemDataDto> markItemPlayed(BaseItemId itemId) async {
  assert(_verifyCallable());
  final response = await jellyfinApi.markItemAsPlayed(
    userId: _finampUserHelper.currentUser!.id,
    itemId: itemId,
  );
  return UserItemDataDto.fromJson(response as Map<String, dynamic>);
}

Future<UserItemDataDto> markItemUnplayed(BaseItemId itemId) async {
  // same shape with markItemAsUnplayed
}

// Option B only — surgical unmark that preserves play count / last played date:
Future<UserItemDataDto> setItemPlayedFalse(BaseItemId itemId) async {
  assert(_verifyCallable());
  final userId = _finampUserHelper.currentUser!.id;
  final current = await jellyfinApi.getItemUserData(userId: userId, itemId: itemId);
  final dto = UserItemDataDto.fromJson(current as Map<String, dynamic>);
  dto.played = false; // keep everything else exactly as the server has it
  final response = await jellyfinApi.updateItemUserData(
    userId: userId,
    itemId: itemId,
    userData: dto,
  );
  return UserItemDataDto.fromJson(response as Map<String, dynamic>);
}
```

(The server returns the fresh `UserItemDataDto` from all of these — use it to update
cached DTOs, step 5.)

## Step 3 — Automatic behavior (`lib/services/playback_history_service.dart`)

**Option A: nothing to do.** The TODO at line 413 can be deleted with a comment pointing
at this doc — the server already marks played on start, and auto-unmarking is out of scope.

**Option B: flip the hook to an unmark-on-quick-skip.** Same location (after the stop
report succeeds in `onTrackChanged`; fires on natural end and user skip; offline
early-return already protects offline mode):

```dart
await _jellyfinApiHelper.stopPlaybackProgress(previousTrackPlaybackData);
await _unmarkQuickSkipIfNotListened(previousItem!.item, previousTrackPlaybackData);
```

```dart
/// The server marks tracks played at playback *start* (SessionManager.OnPlaybackStart).
/// Undo that for skips that didn't listen enough to count in Finamp's own history —
/// surgically (flip played only), because MarkUnplayedItem would wipe play history.
Future<void> _unmarkQuickSkipIfNotListened(BaseItemDto item, PlaybackProgressInfo stopData) async {
  if (item.finampOffline == true || item.id.raw.isEmpty) return;
  final position = Duration(microseconds: stopData.positionTicks ?? 0); // ticks are 100ns
  final duration = item.duration;
  final listened = duration == null
      ? position >= const Duration(seconds: 30)
      : position >= duration - _playedThroughSlack(duration) || position >= duration * 0.2;
  if (listened) return;
  try {
    item.userData = await _jellyfinApiHelper.setItemPlayedFalse(item.id);
  } catch (e) {
    _playbackHistoryServiceLogger.warning("Failed to unmark quick skip", e);
  }
}
```

Known gaps (accepted): the stop report itself failing means no unmark (same as existing
behavior); `reportPlaybackStopped()` (full stop / app kill) would need the same hook if
app-kills should be covered; the server-side `PlayCount` bump from the skipped start is
*not* undoable (no decrement endpoint — `MarkUnplayedItem` zeroes it, `UpdateItemUserData`
read-modify-write could, at the cost of another race window; not worth it).

## Step 4 — Manual "mark as unplayed" (provider + menu entry)

Worth building in **both** options — it's the fix for polluted state and the thing users
will actually touch.

### 4a. `lib/services/played_state_provider.dart`

A trimmed copy of `IsFavorite` (`favorite_provider.dart`): drop the downloads-service
fallback and favorites resync; keep the `_changed` / `ref.keepAlive()` pattern (queue DTOs
go stale the same way).

```dart
@riverpod
class IsPlayed extends _$IsPlayed {
  bool _changed = false;

  @override
  bool build(BaseItemDto? item) => item?.userData?.played ?? false;

  Future<void> updatePlayed(bool played) async {
    if (FinampSettingsHelper.finampSettings.isOffline) {
      GlobalSnackbar.message((context) => AppLocalizations.of(context)!.notAvailableInOfflineMode);
      return;
    }
    final oldState = state;
    ref.keepAlive();
    _changed = true;
    final api = GetIt.instance<JellyfinApiHelper>();
    try {
      final userData = played
          ? await api.markItemPlayed(item!.id)
          : await api.markItemUnplayed(item!.id);
      state = userData.played ?? false;
      item!.userData = userData;
      FeedbackHelper.feedback(FeedbackType.heavy);
    } catch (e) {
      state = oldState;
      GlobalSnackbar.error(e);
    }
  }
}
```

Two notes:

- **Marking unplayed resets the whole user history for the item** (play count, last played
  date, resume position — see the semantics table). That's the correct expectation for a
  manual "mark as unplayed" (it's what the server intends the endpoint for, and what users
  mean by "let me start this over"), but the menu label/tooltip should not promise
  "keep play count".
- The "mark as played" direction is mostly redundant for music (server already did it at
  start) but harmless and useful for items where it didn't. Keep both directions.
- If `build` ever needs fresh state for items whose `userData` is null (the case
  `IsFavorite` handles by re-fetching via `getItemById`), copy that block too.

### 4b. `lib/menus/components/menuEntries/toggle_played_menu_entry.dart`

Near-clone of `ToggleFavoriteMenuEntry`:

```dart
class TogglePlayedMenuEntry extends ConsumerWidget implements HideableMenuEntry {
  final BaseItemDto baseItem;

  const TogglePlayedMenuEntry({super.key, required this.baseItem});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isPlayed = ref.watch(isPlayedProvider(baseItem));
    return Visibility(
      visible: !ref.watch(finampSettingsProvider.isOffline),
      child: MenuEntry(
        icon: isPlayed ? TablerIcons.circle_dotted : TablerIcons.circle_check,
        title: isPlayed
            ? AppLocalizations.of(context)!.markAsUnplayed
            : AppLocalizations.of(context)!.markAsPlayed,
        onTap: () async {
          await ref.read(isPlayedProvider(baseItem).notifier).updatePlayed(!isPlayed);
          if (context.mounted) Navigator.pop(context);
        },
      ),
    );
  }

  @override
  bool get isVisible => !FinampSettingsHelper.finampSettings.isOffline;
}
```

### 4c. Wiring

- Add the entry to `lib/menus/track_menu.dart` next to `ToggleFavoriteMenuEntry`
  (and optionally `album_menu.dart` / `playlist_menu.dart`).
- Add `markAsPlayed` / `markAsUnplayed` strings to `lib/l10n/app_en.arb`
  (other locales fall back to English until translated).

## Step 5 — Polish / follow-ups

- **Stale cache**: `item.userData = ...` fixes the in-memory DTO, but riverpod caches
  (`album_screen_provider`, `item_by_id_provider`) and the Isar-backed item cache still
  show old played state until refetch. Invalidate the relevant providers after a manual
  toggle; the automatic path (Option B) mutates the queue item directly.
- **Unplayed filter**: Finamp's `getItems` doesn't expose the `IsPlayed` query param yet.
  Adding it + a filter toggle lets Finamp itself benefit (an "Unplayed" view is a classic
  music-app ask). This is the payoff — it works off server state, so it benefits from
  *any* of the above.
- **Play counts**: there is no "decrement play count" endpoint. Skips inflate `PlayCount`
  irreparably short of a full reset or a racy read-modify-write. Accept it.

## Testing

- Unit-test the Option B heuristic (null duration, exactly-20%, slack boundary,
  29s skip → unmark fires, 31s skip → doesn't).
- Manual: play a track to the end → server shows played (already true today via start
  report — verify nothing regressed); skip after 5s → Option B: `played` flips back,
  `playCount` preserved; manual unmark in track menu → play count/last-played reset
  (expected), icon updates immediately, error path shows snackbar and reverts.
- Offline mode → no calls (verify via server log).

## Footprint

- **Option A**: 2 chopper methods, 2 helper methods, 1 provider file, 1 menu entry +
  wiring, 2 l10n strings, 1 codegen run. Delete the stale TODO.
- **Option B**: + 2 chopper methods, 1 helper method, ~25 lines in the history service.

The risky parts: Option B's race window and the whole-row-overwrite trap (mitigated by
read-modify-write); Option A has none beyond the usual stale-cache handling.
