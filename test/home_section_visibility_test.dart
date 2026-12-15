import 'package:finamp/components/HomeScreen/home_screen_content.dart';
import 'package:finamp/l10n/app_localizations.dart';
import 'package:finamp/models/finamp_models.dart';
import 'package:finamp/models/jellyfin_models.dart';
import 'package:finamp/models/music_models.dart';
import 'package:finamp/services/finamp_settings_helper.dart';
import 'package:finamp/services/jellyfin_api_helper.dart';
import 'package:finamp/services/music_providers.dart';
import 'package:finamp/services/music_screen_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_tabler_icons/flutter_tabler_icons.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:infinite_scroll_pagination/infinite_scroll_pagination.dart';

final _section = HomeScreenSectionConfiguration(
  base: TabsHomeSection(libraryId: allLibraryPlaceholder, contentType: ContentType.albums),
  sortConfig: SortAndFilterConfiguration.defaultSort,
);

final _source = QueueItemSource.rawId(
  type: QueueItemSourceType.homeScreenSection,
  name: QueueItemSourceName(type: QueueItemSourceNameType.homeScreenSection),
  id: 'visibility-test',
);

final _displayable = PrecalculatedPlayable(source: _source, tracks: []);

final _unavailable = UnavailableHomeSectionPlayable(source: _source, section: _section);

/// PagedContent stub that serves a fixed paging state instead of hitting the API.
class _StubPagedContent extends PagedContent {
  _StubPagedContent(this._state);

  final PagingState<int, FinampDisplayableOrPlayable> _state;

  @override
  PagingState<int, FinampDisplayableOrPlayable> build(FinampDisplayable<FinampDisplayableOrPlayable> request) =>
      _state;

  @override
  void fetchHomeScreenItems() {}
}

FinampSettings _settings({bool isOffline = false}) => FinampSettings(
  downloadLocations: [],
  downloadLocationsMap: {},
  tabSortBy: {},
  tabSortOrder: {},
  homeScreenConfiguration: const FinampHomeScreenConfiguration(actions: [], sections: []),
  gridImageSize: 160,
  homeScreenImageSize: 160,
  deviceId: 'home-section-visibility-test',
  isOffline: isOffline,
);

Future<void> _pumpSection(WidgetTester tester, {required ProviderContainer container}) async {
  await container.read(finampSettingsProvider.future);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: CustomScrollView(slivers: [HomeScreenSection(sectionInfo: _section)]),
        ),
      ),
    ),
  );
  await tester.pump();
  // The resolveSectionProvider override is async; let it complete and rebuild.
  await tester.pump();
}

ProviderContainer _container({
  required FinampSettings settings,
  FinampDisplayable<FinampPlayable>? displayable,
  PagingState<int, FinampDisplayableOrPlayable>? pageState,
}) {
  final overrides = <Override>[
    finampSettingsProvider.overrideWith((ref) => Stream.value(settings)),
    if (displayable != null) resolveSectionProvider(_section).overrideWith((ref) async => displayable),
    if (pageState != null) pagedContentProvider(_displayable).overrideWith(() => _StubPagedContent(pageState)),
  ];
  return ProviderContainer(overrides: overrides);
}

/// Fake server that answers every item query with zero results, for
/// end-to-end runs through the real resolve + paging pipeline.
class _EmptyApi extends Fake implements JellyfinApiHelper {
  int calls = 0;

  @override
  Future<QueryResult_BaseItemDto> getItemsWithTotalRecordCount({
    BaseItemDto? parentItem,
    BaseItemId? libraryFilter,
    String? includeItemTypes,
    String? sortBy,
    String? sortOrder,
    String? searchTerm,
    List<BaseItemId>? itemIds,
    List<BaseItemId>? albumIds,
    String? filters,
    String? fields,
    bool? recursive,
    ArtistType? artistType,
    BaseItemId? genreFilter,
    bool? isFavorite,
    String? nameStartsWith,
    String? nameLessThan,
    int? startIndex,
    int? limit,
  }) async {
    calls++;
    return QueryResult_BaseItemDto(totalRecordCount: 0, startIndex: 0, items: []);
  }
}

void main() {
  testWidgets('hides a home section whose items loaded but are empty', (tester) async {
    final container = _container(
      settings: _settings(),
      displayable: _displayable,
      pageState: PagingState(pages: [[]], keys: [0], isLoading: false, hasNextPage: false, error: null),
    );
    addTearDown(container.dispose);

    await _pumpSection(tester, container: container);

    expect(tester.takeException(), isNull);
    // Header (title + show-all chevron) and content are gone entirely.
    expect(find.byIcon(TablerIcons.chevron_right), findsNothing);
  });

  testWidgets('hides a home section whose contents are not available offline', (tester) async {
    final container = _container(settings: _settings(isOffline: true), displayable: _unavailable);
    addTearDown(container.dispose);

    await _pumpSection(tester, container: container);

    expect(tester.takeException(), isNull);
    expect(find.byIcon(TablerIcons.chevron_right), findsNothing);
  });

  testWidgets('keeps a loading home section visible while it resolves', (tester) async {
    final container = _container(
      settings: _settings(),
      displayable: _displayable,
      pageState: PagingState(pages: null, keys: null, isLoading: true, hasNextPage: true, error: null),
    );
    addTearDown(container.dispose);

    await _pumpSection(tester, container: container);

    expect(tester.takeException(), isNull);
    expect(find.byIcon(TablerIcons.chevron_right), findsOneWidget);
  });

  testWidgets('keeps an errored home section visible so it can be retried', (tester) async {
    final container = _container(
      settings: _settings(),
      displayable: _displayable,
      pageState: PagingState(
        pages: null,
        keys: null,
        isLoading: false,
        hasNextPage: true,
        error: Exception('boom'),
      ),
    );
    addTearDown(container.dispose);

    await _pumpSection(tester, container: container);

    expect(tester.takeException(), isNull);
    expect(find.byIcon(TablerIcons.chevron_right), findsOneWidget);
  });

  testWidgets('keeps a stale offline section visible while online resolves it', (tester) async {
    // Online, an UnavailableHomeSectionPlayable is a stale value that is about
    // to be replaced, so the section must stay visible (as a skeleton).
    final container = _container(settings: _settings(), displayable: _unavailable);
    addTearDown(container.dispose);

    await _pumpSection(tester, container: container);

    expect(tester.takeException(), isNull);
    expect(find.byIcon(TablerIcons.chevron_right), findsOneWidget);
  });

  testWidgets('hides an empty favorite section end to end through the real paging pipeline', (tester) async {
    // Like a "Favorite Tracks" section on a server with no favorites: real
    // resolveSection + real PagedContent + a server that returns zero items.
    final section = HomeScreenSectionConfiguration(
      base: TabsHomeSection(libraryId: allLibraryPlaceholder, contentType: ContentType.tracks),
      sortConfig: SortAndFilterConfiguration(
        sortBy: SortBy.datePlayed,
        sortOrder: SortOrder.descending,
        filters: {ItemFilter(type: ItemFilterType.isFavorite)},
      ),
    );

    final api = _EmptyApi();
    GetIt.instance.registerSingleton<JellyfinApiHelper>(api);
    final container = _container(settings: _settings());
    GetIt.instance.registerSingleton<ProviderContainer>(container);
    addTearDown(() {
      container.dispose();
      GetIt.instance.reset();
    });
    await container.read(finampSettingsProvider.future);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: CustomScrollView(slivers: [HomeScreenSection(sectionInfo: section)])),
        ),
      ),
    );

    // While loading, the section (and its skeleton) stay visible.
    await tester.pump();
    expect(find.byIcon(TablerIcons.chevron_right), findsOneWidget);

    // Let the fetch and the empty result land.
    for (var i = 0; i < 6 && api.calls == 0; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(api.calls, greaterThan(0), reason: 'the empty result should actually be fetched');
    expect(find.text('No items available.'), findsNothing);
    expect(find.byIcon(TablerIcons.chevron_right), findsNothing, reason: 'the section should be hidden');
    expect(tester.takeException(), isNull);
  });
}
