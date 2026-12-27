import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kroma_tv/core/theme/app_theme.dart';
import 'package:kroma_tv/core/utils/channel_name_normalizer.dart';
import 'package:kroma_tv/core/widgets/tv_focusable.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/channel.dart';
import 'package:kroma_tv/data/models/epg_program.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/data/services/account_sync_service.dart';
import 'package:kroma_tv/data/services/warp_vpn_service.dart';
import 'package:kroma_tv/features/player_screen/header_navigation.dart';
import 'package:kroma_tv/features/player_screen/widgets/channel_epg_guide_dialog.dart';
import 'package:kroma_tv/features/player_screen/widgets/hero_preview_section.dart';
import 'package:kroma_tv/features/player_screen/widgets/osd_channel_banner.dart';
import 'package:kroma_tv/features/player_screen/widgets/quick_search_overlay.dart';
import 'package:kroma_tv/features/player_screen/widgets/top_header_bar.dart';
import 'package:kroma_tv/features/player_screen/widgets/volume_scroll_listener.dart';
import 'package:kroma_tv/features/vod/widgets/vod_catalog_view.dart';
import 'package:kroma_tv/features/vod/widgets/vod_nuvio_shelves.dart';
import 'package:kroma_tv/player/iptv_player_controller.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('list controls can be reached with arrows and activated', (
    tester,
  ) async {
    final titleFocusNode = FocusNode();
    final refreshFocusNode = FocusNode();
    final deleteFocusNode = FocusNode();
    var parentActivated = false;
    var refreshActivated = false;
    var deleteActivated = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Row(
            children: [
              TvFocusable(
                focusNode: titleFocusNode,
                autofocus: true,
                onTap: () => parentActivated = true,
                builder: (_, _, _) => const SizedBox(
                  width: 200,
                  height: 60,
                  child: Text('Lista'),
                ),
              ),
              IconButton(
                focusNode: refreshFocusNode,
                onPressed: () => refreshActivated = true,
                icon: const Icon(Icons.refresh),
              ),
              IconButton(
                focusNode: deleteFocusNode,
                onPressed: () => deleteActivated = true,
                icon: const Icon(Icons.delete),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(refreshFocusNode.hasFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(refreshActivated, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(deleteFocusNode.hasFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(deleteActivated, isTrue);
    expect(parentActivated, isFalse);
    titleFocusNode.dispose();
    refreshFocusNode.dispose();
    deleteFocusNode.dispose();
  });

  testWidgets('TvFocusable does not intercept a nested child control', (
    tester,
  ) async {
    final childFocusNode = FocusNode();
    var parentActivated = false;
    var childActivated = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: TvFocusable(
            onTap: () => parentActivated = true,
            builder: (_, _, _) => IconButton(
              focusNode: childFocusNode,
              onPressed: () => childActivated = true,
              icon: const Icon(Icons.refresh),
            ),
          ),
        ),
      ),
    );
    childFocusNode.requestFocus();
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(childActivated, isTrue);
    expect(parentActivated, isFalse);
    childFocusNode.dispose();
  });

  testWidgets('TvTextField lets arrows pass freely without trapping focus', (
    tester,
  ) async {
    final c1 = TextEditingController(text: 'Mi Lista IPTV');
    final c2 = TextEditingController();
    var submitted = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TvTextField(
                  controller: c1,
                  labelText: 'Nombre',
                  autofocus: true,
                ),
                const SizedBox(height: 12),
                TvTextField(
                  controller: c2,
                  labelText: 'URL',
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: () => submitted = true,
                  child: const Text('Importar'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Initially focused on 'Nombre' in navigation mode (NOT editing -> EditableText not mounted)
    expect(find.byType(EditableText), findsNothing);

    // Arrow down moves straight to 'URL' without getting trapped!
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.byType(EditableText), findsNothing);

    // Press Enter on 'URL' -> enters edit mode, EditableText appears!
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(EditableText), findsOneWidget);

    // Type URL while editing
    await tester.enterText(find.byType(EditableText), 'https://tv.test/a.m3u');
    expect(c2.text, 'https://tv.test/a.m3u');

    // Arrow down exits edit mode and lands on 'Importar' button!
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.byType(EditableText), findsNothing);

    // Press Enter activates 'Importar'
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(submitted, isTrue);

    c1.dispose();
    c2.dispose();
  });

  testWidgets(
    'Header navigation reaches Ajustes and arrowDown enters shelves',
    (tester) async {
      final headerNode = FocusNode(debugLabel: 'Header');
      final tab1 = FocusNode(debugLabel: 'LiveTab');
      final tab2 = FocusNode(debugLabel: 'MoviesTab');
      final tab3 = FocusNode(debugLabel: 'SeriesTab');
      final settings = FocusNode(debugLabel: 'Settings');
      final card1 = FocusNode(debugLabel: 'Card1');
      final card2 = FocusNode(debugLabel: 'Card2');
      final cardRow2 = FocusNode(debugLabel: 'CardRow2');
      var settingsActivated = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Column(
              children: [
                Focus(
                  focusNode: headerNode,
                  canRequestFocus: false,
                  skipTraversal: true,
                  onKeyEvent: (_, event) {
                    return handleHeaderSectionTabKeyEvent(
                      event,
                      primaryFocus: FocusManager.instance.primaryFocus,
                      liveTabNode: tab1,
                      moviesTabNode: tab2,
                      seriesTabNode: tab3,
                    );
                  },
                  child: FocusTraversalGroup(
                    child: SizedBox(
                      height: 54,
                      child: Row(
                        children: [
                          TvFocusable(
                            focusNode: tab1,
                            autofocus: true,
                            onTap: () {},
                            builder: (_, _, _) => const SizedBox(
                              width: 120,
                              height: 36,
                              child: Text('TV'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          TvFocusable(
                            focusNode: tab2,
                            onTap: () {},
                            builder: (_, _, _) => const SizedBox(
                              width: 120,
                              height: 36,
                              child: Text('Películas'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          TvFocusable(
                            focusNode: tab3,
                            onTap: () {},
                            builder: (_, _, _) => const SizedBox(
                              width: 120,
                              height: 36,
                              child: Text('Series'),
                            ),
                          ),
                          const SizedBox(width: 12),
                          TvFocusable(
                            focusNode: settings,
                            onTap: () => settingsActivated = true,
                            builder: (_, _, _) => const SizedBox(
                              width: 120,
                              height: 36,
                              child: Text('Ajustes'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: ListView(
                    children: [
                      Row(
                        children: [
                          TvFocusable(
                            focusNode: card1,
                            onTap: () {},
                            builder: (_, _, _) => const SizedBox(
                              width: 150,
                              height: 180,
                              child: Text('Movie 1'),
                            ),
                          ),
                          const SizedBox(width: 16),
                          TvFocusable(
                            focusNode: card2,
                            onTap: () {},
                            builder: (_, _, _) => const SizedBox(
                              width: 150,
                              height: 180,
                              child: Text('Movie 2'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          TvFocusable(
                            focusNode: cardRow2,
                            onTap: () {},
                            builder: (_, _, _) => const SizedBox(
                              width: 150,
                              height: 180,
                              child: Text('Movie Row 2'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(headerNode.hasFocus, isTrue);
      expect(tab1.hasFocus, isTrue);

      // Right moves across header tabs
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(tab2.hasFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(tab3.hasFocus, isTrue);

      // The end of the section tabs must not trap focus before Ajustes.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(settings.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(settingsActivated, isTrue);

      // Down escapes header into VOD cards!
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(headerNode.hasFocus, isFalse);
      expect(card1.hasFocus || card2.hasFocus, isTrue);

      // Move right from card1 -> card2
      card1.requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(card2.hasFocus, isTrue);

      // Move down to row 2
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(cardRow2.hasFocus, isTrue);

      // Move up -> row 1 -> header!
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(card1.hasFocus || card2.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(headerNode.hasFocus, isTrue);

      headerNode.dispose();
      tab1.dispose();
      tab2.dispose();
      tab3.dispose();
      settings.dispose();
      card1.dispose();
      card2.dispose();
      cardRow2.dispose();
    },
  );

  testWidgets(
    'Live TV Focus.onKeyEvent consumes arrowUp and NEVER lets focus jump to TopHeaderBar',
    (tester) async {
      final headerNode = FocusNode(debugLabel: 'Header');
      final tvTab = FocusNode(debugLabel: 'TvTab');
      final moviesTab = FocusNode(debugLabel: 'MoviesTab');
      final seriesTab = FocusNode(debugLabel: 'SeriesTab');
      final liveGuideNode = FocusNode(debugLabel: 'LiveGuide');
      var selectedIdx = 6;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Column(
              children: [
                Focus(
                  focusNode: headerNode,
                  canRequestFocus: false,
                  skipTraversal: true,
                  child: FocusTraversalGroup(
                    child: SizedBox(
                      height: 54,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          TvFocusable(
                            focusNode: tvTab,
                            onTap: () {},
                            builder: (_, _, _) => const SizedBox(
                              width: 110,
                              height: 36,
                              child: Text('TV'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          TvFocusable(
                            focusNode: moviesTab,
                            onTap: () {},
                            builder: (_, _, _) => const SizedBox(
                              width: 110,
                              height: 36,
                              child: Text('Películas'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          TvFocusable(
                            focusNode: seriesTab,
                            onTap: () {},
                            builder: (_, _, _) => const SizedBox(
                              width: 110,
                              height: 36,
                              child: Text('Series'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: Focus(
                    focusNode: liveGuideNode,
                    autofocus: true,
                    onKeyEvent: (_, event) {
                      if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                        return KeyEventResult.ignored;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                        if (selectedIdx > 0) selectedIdx--;
                        return KeyEventResult.handled;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                        selectedIdx++;
                        return KeyEventResult.handled;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                        tvTab.requestFocus();
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    child: const ColoredBox(color: AppColors.bgVoid),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(liveGuideNode.hasFocus, isTrue);
      expect(headerNode.hasFocus, isFalse);

      // Press arrowUp 10 times straight — must decrement to 0 and NEVER jump to Series/Películas/TV!
      for (var i = 0; i < 10; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(liveGuideNode.hasFocus, isTrue);
        expect(headerNode.hasFocus, isFalse);
        expect(seriesTab.hasFocus, isFalse);
      }
      expect(selectedIdx, 0);

      // Press arrowLeft -> intentionally moves focus up to TopHeaderBar
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(headerNode.hasFocus, isTrue);
      expect(tvTab.hasFocus, isTrue);

      headerNode.dispose();
      tvTab.dispose();
      moviesTab.dispose();
      seriesTab.dispose();
      liveGuideNode.dispose();
    },
  );

  testWidgets(
    'ContinueWatchingCard opens options menu on Windows right-click and triggers actions',
    (tester) async {
      var resumed = false;
      var moreInfo = false;
      var removed = false;

      const sampleMovie = VodItem(
        id: 42,
        playlistId: 1,
        contentType: MediaContentType.movie,
        title: 'Dune: Parte Dos (2024)',
        cleanTitle: 'Dune: Parte Dos',
        normalizedTitle: 'dunepartedos',
        groupName: 'Cine',
        streamUrl: 'https://example.com/dune.mkv',
        resumePositionSec: 1200,
        durationSec: 7200,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                height: 162,
                child: ContinueWatchingCard(
                  item: sampleMovie,
                  onTap: () => resumed = true,
                  onPlayFromStart: () {},
                  onMoreInfo: () => moreInfo = true,
                  onRemove: () => removed = true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Right-click (secondary button) opens options menu
      final center = tester.getCenter(find.byType(ContinueWatchingCard));
      await tester.tapAt(center, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();

      expect(find.text('Reanudar'), findsOneWidget);
      expect(find.text('Ver desde el inicio'), findsOneWidget);
      expect(find.text('Más información'), findsOneWidget);
      expect(find.text('Eliminar de continuar viendo'), findsOneWidget);

      await tester.tap(find.text('Más información'));
      await tester.pumpAndSettle();
      expect(moreInfo, isTrue);
      expect(resumed, isFalse);

      // Right-click again and remove from continue watching
      await tester.tapAt(center, buttons: kSecondaryMouseButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Eliminar de continuar viendo'));
      await tester.pumpAndSettle();
      expect(removed, isTrue);
    },
  );

  testWidgets('OsdTopBackBar invokes onBack when tapped while visible', (
    tester,
  ) async {
    var wentBack = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: OsdTopBackBar(
            visible: true,
            onBack: () => wentBack = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Volver'), findsOneWidget);
    await tester.tap(find.text('Volver'));
    await tester.pumpAndSettle();
    expect(wentBack, isTrue);
  });

  testWidgets(
    'NuvioHorizontalShelf vertical navigation always focuses leftmost card',
    (tester) async {
      final shelf1Handle = NuvioShelfFocusHandle();
      final shelf2Handle = NuvioShelfFocusHandle();
      final s1Nodes = List.generate(4, (i) => FocusNode(debugLabel: 'S1_$i'));
      final s2Nodes = List.generate(4, (i) => FocusNode(debugLabel: 'S2_$i'));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: ListView(
              children: [
                NuvioHorizontalShelf(
                  title: 'Fila 1',
                  height: 120,
                  itemCount: 4,
                  focusHandle: shelf1Handle,
                  onMoveDown: shelf2Handle.focusLeftmost,
                  itemBuilder: (_, i) => TvFocusable(
                    focusNode: s1Nodes[i],
                    autofocus: i == 2,
                    onTap: () {},
                    builder: (_, _, _) => SizedBox(
                      width: 140,
                      height: 100,
                      child: Text('F1-$i'),
                    ),
                  ),
                ),
                NuvioHorizontalShelf(
                  title: 'Fila 2',
                  height: 120,
                  itemCount: 4,
                  focusHandle: shelf2Handle,
                  onMoveUp: shelf1Handle.focusLeftmost,
                  itemBuilder: (_, i) => TvFocusable(
                    focusNode: s2Nodes[i],
                    onTap: () {},
                    builder: (_, _, _) => SizedBox(
                      width: 140,
                      height: 100,
                      child: Text('F2-$i'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Starts focused on card index 2 (middle of Row 1)
      expect(s1Nodes[2].hasFocus, isTrue);

      // Arrow down must land on Row 2 leftmost card (index 0), NOT index 2!
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(s2Nodes[0].hasFocus, isTrue);

      // Move right in Row 2, then Arrow up must land on Row 1 leftmost card (index 0)!
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(s2Nodes[1].hasFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(s1Nodes[0].hasFocus, isTrue);

      for (final n in [...s1Nodes, ...s2Nodes]) {
        n.dispose();
      }
    },
  );

  testWidgets('VodItem credits parsing and PersonShelfCardTile interaction', (
    tester,
  ) async {
    const item = VodItem(
      id: 7,
      playlistId: 1,
      contentType: MediaContentType.movie,
      title: 'Dune',
      cleanTitle: 'Dune',
      normalizedTitle: 'dune',
      groupName: 'Sci-Fi',
      streamUrl: 'https://example.com/dune.mp4',
      director: 'Denis Villeneuve, Denis Villeneuve',
      castNames: 'Timothée Chalamet, Rebecca Ferguson, Oscar Isaac, timothée chalamet',
    );
    expect(item.directorList, ['Denis Villeneuve']);
    expect(item.castList, ['Timothée Chalamet', 'Rebecca Ferguson', 'Oscar Isaac']);

    var tapped = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              height: 104,
              child: PersonShelfCardTile(
                person: const PersonShelfCard(
                  name: 'Denis Villeneuve',
                  isDirector: true,
                  count: 4,
                ),
                onTap: () => tapped = true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Denis Villeneuve'), findsOneWidget);
    expect(find.text('Dirección'), findsOneWidget);
    expect(find.text('4 títulos'), findsOneWidget);
    await tester.tap(find.byType(PersonShelfCardTile));
    await tester.pumpAndSettle();
    expect(tapped, isTrue);
  });

  testWidgets(
    'VolumeScrollListener adjusts volume only while pointer is over the player area on desktop',
    (tester) async {
      final deltas = <double>[];

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Row(
              children: [
                VolumeScrollListener(
                  enabled: true,
                  isDesktopOverride: true,
                  onVolumeDelta: deltas.add,
                  child: const SizedBox(
                    key: ValueKey('mini-player'),
                    width: 320,
                    height: 180,
                    child: ColoredBox(color: Colors.black),
                  ),
                ),
                const SizedBox(
                  key: ValueKey('outside-area'),
                  width: 320,
                  height: 180,
                  child: ColoredBox(color: Colors.grey),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final playerCenter = tester.getCenter(find.byKey(const ValueKey('mini-player')));
      final outsideCenter = tester.getCenter(find.byKey(const ValueKey('outside-area')));

      // Wheel up over player -> volume +5
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: playerCenter,
          scrollDelta: const Offset(0, -100),
        ),
      );
      // Wheel down over player -> volume -5
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: playerCenter,
          scrollDelta: const Offset(0, 100),
        ),
      );
      // Pure horizontal scroll over player -> ignored
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: playerCenter,
          scrollDelta: const Offset(100, 0),
        ),
      );
      // Wheel scroll outside player bounds -> ignored
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: outsideCenter,
          scrollDelta: const Offset(0, -100),
        ),
      );
      await tester.pump();

      expect(deltas, [5.0, -5.0]);
    },
  );

  testWidgets(
    'VolumeScrollListener ignores wheel events when disabled or on non-desktop platforms',
    (tester) async {
      final deltas = <double>[];

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Column(
              children: [
                VolumeScrollListener(
                  enabled: false,
                  isDesktopOverride: true,
                  onVolumeDelta: deltas.add,
                  child: const SizedBox(
                    key: ValueKey('disabled-player'),
                    width: 200,
                    height: 120,
                    child: ColoredBox(color: Colors.black),
                  ),
                ),
                VolumeScrollListener(
                  enabled: true,
                  isDesktopOverride: false,
                  onVolumeDelta: deltas.add,
                  child: const SizedBox(
                    key: ValueKey('android-player'),
                    width: 200,
                    height: 120,
                    child: ColoredBox(color: Colors.black),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: tester.getCenter(find.byKey(const ValueKey('disabled-player'))),
          scrollDelta: const Offset(0, -100),
        ),
      );
      tester.binding.handlePointerEvent(
        PointerScrollEvent(
          position: tester.getCenter(find.byKey(const ValueKey('android-player'))),
          scrollDelta: const Offset(0, -100),
        ),
      );
      await tester.pump();

      expect(deltas, isEmpty);
    },
  );

  testWidgets('MiniPlayerControlBar exposes Stop button and triggers onStop', (
    tester,
  ) async {
    var stopped = false;
    var mutedToggled = false;
    var videoOnlyTapped = false;
    var fullscreenTapped = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: MiniPlayerControlBar(
              channelName: 'La 1 FHD',
              resolutionBadge: '1080p',
              fpsBadge: '50fps',
              isMuted: false,
              onStop: () => stopped = true,
              onToggleMute: () => mutedToggled = true,
              onVideoOnly: () => videoOnlyTapped = true,
              onEnterMonitorFullscreen: () => fullscreenTapped = true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('La 1 FHD'), findsOneWidget);
    expect(find.byTooltip('Parar vídeo'), findsOneWidget);
    expect(find.byIcon(Icons.stop_rounded), findsOneWidget);

    await tester.tap(find.byTooltip('Parar vídeo'));
    await tester.pumpAndSettle();
    expect(stopped, isTrue);
    expect(mutedToggled, isFalse);
    expect(videoOnlyTapped, isFalse);
    expect(fullscreenTapped, isFalse);
  });

  testWidgets(
    'QuickSearchOverlay opens Movie and Series details instead of direct playback and supports filter tabs',
    (tester) async {
      VodItem? openedMovie;
      SeriesSummary? openedSeries;
      SearchHit? playedChannel;
      PersonShelfCard? openedPerson;
      var closedCount = 0;

      const sampleMovie = VodItem(
        id: 101,
        playlistId: 1,
        contentType: MediaContentType.movie,
        title: 'Origen (2010)',
        cleanTitle: 'Origen',
        normalizedTitle: 'origen',
        groupName: 'ES | NETFLIX | Ciencia Ficción',
        streamUrl: 'https://example.com/origen.mkv',
        year: 2010,
        rating: 8.8,
        director: 'Christopher Nolan',
        castNames: 'Leonardo DiCaprio, Elliot Page',
      );
      const sampleSeries = SeriesSummary(
        playlistId: 1,
        seriesName: 'Chernobyl',
        normalizedTitle: 'chernobyl',
        groupName: 'ES | HBO | Drama',
        episodeCount: 5,
        seasonCount: 1,
        year: 2019,
        rating: 9.4,
        castNames: 'Jared Harris, Stellan Skarsgård',
      );
      const sampleHit = SearchHit(
        channel: Channel(
          id: 9,
          playlistId: 1,
          channelNumber: 9,
          name: 'M+ Cine FHD',
          normalizedName: 'mcine',
          groupName: 'Cine',
          streamUrl: 'https://example.com/live/mcine.ts',
        ),
      );
      const samplePerson = PersonShelfCard(
        name: 'Christopher Nolan',
        isDirector: true,
        count: 6,
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: QuickSearchOverlay(
                searchOverride: (q) async => const UnifiedSearchResults(
                  movies: [sampleMovie],
                  series: [sampleSeries],
                  liveHits: [sampleHit],
                  people: [samplePerson],
                ),
                onOpenMovieDetail: (m) => openedMovie = m,
                onOpenSeriesDetail: (s) => openedSeries = s,
                onPlayChannel: (h) => playedChannel = h,
                onOpenPerson: (p) => openedPerson = p,
                onClose: () => closedCount++,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'nolan');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      // All categories are visible in "Todo"
      expect(find.text('Origen'), findsOneWidget);
      expect(find.text('Chernobyl'), findsOneWidget);
      expect(find.text('M+ Cine FHD'), findsOneWidget);
      expect(find.text('Christopher Nolan'), findsOneWidget);

      // Tapping a movie must open MovieDetailDialog callback (never play)
      await tester.tap(find.text('Origen'));
      await tester.pumpAndSettle();
      expect(openedMovie?.cleanTitle, 'Origen');
      expect(playedChannel, isNull);
      expect(closedCount, 1);

      // Switching to Series tab filters to series only and tapping opens SeriesDetailDialog
      await tester.tap(find.textContaining('Series'));
      await tester.pumpAndSettle();
      expect(find.text('Origen'), findsNothing);
      expect(find.text('Chernobyl'), findsOneWidget);

      await tester.tap(find.text('Chernobyl'));
      await tester.pumpAndSettle();
      expect(openedSeries?.seriesName, 'Chernobyl');
      expect(playedChannel, isNull);
      expect(closedCount, 2);

      // Switching to TV tab plays channel
      await tester.tap(find.textContaining('TV'));
      await tester.pumpAndSettle();
      expect(find.text('M+ Cine FHD'), findsOneWidget);
      await tester.tap(find.text('M+ Cine FHD'));
      await tester.pumpAndSettle();
      expect(playedChannel?.channel.name, 'M+ Cine FHD');

      // Switching to Reparto tab triggers person explorer callback
      await tester.tap(find.textContaining('Reparto'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Christopher Nolan'));
      await tester.pumpAndSettle();
      expect(openedPerson?.name, 'Christopher Nolan');
    },
  );

  testWidgets(
    'VodHeroBanner rotates automatically, switches via prev/next controls, and moves down cleanly',
    (tester) async {
      final ctaNode = FocusNode(debugLabel: 'TestHeroCta');
      VodItem? openedMovie;
      var movedDown = false;

      const movies = [
        VodItem(
          id: 1,
          playlistId: 1,
          contentType: MediaContentType.movie,
          title: 'Interstellar (2014)',
          cleanTitle: 'Interstellar',
          normalizedTitle: 'interstellar',
          groupName: 'ES | NETFLIX | Ciencia Ficción',
          streamUrl: 'https://example.com/interstellar.mkv',
          year: 2014,
          rating: 9.1,
          metadataFetched: true,
        ),
        VodItem(
          id: 2,
          playlistId: 1,
          contentType: MediaContentType.movie,
          title: 'El Padrino (1972)',
          cleanTitle: 'El Padrino',
          normalizedTitle: 'elpadrino',
          groupName: 'ES | PRIME | Drama',
          streamUrl: 'https://example.com/godfather.mkv',
          year: 1972,
          rating: 9.4,
          metadataFetched: true,
        ),
        VodItem(
          id: 3,
          playlistId: 1,
          contentType: MediaContentType.movie,
          title: 'Dune: Parte Dos (2024)',
          cleanTitle: 'Dune: Parte Dos',
          normalizedTitle: 'dunepartedos',
          groupName: 'ES | HBO | Ciencia Ficción',
          streamUrl: 'https://example.com/dune2.mkv',
          year: 2024,
          rating: 8.9,
          metadataFetched: true,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: SizedBox(
              width: 960,
              height: 540,
              child: VodHeroBanner(
                isSeries: false,
                primaryCtaFocusNode: ctaNode,
                autoRotateInterval: const Duration(milliseconds: 500),
                onMoveDown: () => movedDown = true,
                heroMovies: movies,
                heroSeries: const [],
                onOpenMovieDetail: (m) => openedMovie = m,
                onOpenSeriesDetail: (_) {},
                onPlayMovie: (_) {},
                onToggleMovieFav: (_) {},
                onToggleSeriesFav: (_) {},
                onEnrichMovie: (_) {},
                onEnrichSeries: (_) {},
                onOpenExplorerAll: () {},
                onOpenFavorites: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Interstellar'), findsOneWidget);
      expect(find.byTooltip('Siguiente banner'), findsNothing);
      expect(find.byTooltip('Banner anterior'), findsNothing);

      // Auto-rotation advances to second banner automatically
      await tester.pump(const Duration(milliseconds: 550));
      expect(find.text('El Padrino'), findsOneWidget);

      // Edge ArrowLeft on primary CTA steps back to first banner
      ctaNode.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(find.text('Interstellar'), findsOneWidget);

      // Stepping right across CTA -> Info -> Fav, then edge ArrowRight advances slide
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(find.text('El Padrino'), findsOneWidget);

      // Tapping icon-only Más información button opens movie detail callback
      await tester.tap(find.byTooltip('Más información'));
      await tester.pump();
      expect(openedMovie?.cleanTitle, 'El Padrino');

      // Focusing primary CTA and pressing ArrowDown triggers onMoveDown
      ctaNode.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(movedDown, isTrue);

      ctaNode.dispose();
    },
  );

  testWidgets(
    'ContinueWatchingCard removing via TV menu + orphan Select KeyUp does not replay video',
    (tester) async {
      var resumed = false;
      var removed = false;

      const sampleMovie = VodItem(
        id: 77,
        playlistId: 1,
        contentType: MediaContentType.movie,
        title: 'Gladiator (2000)',
        cleanTitle: 'Gladiator',
        normalizedTitle: 'gladiator',
        groupName: 'Cine',
        streamUrl: 'https://example.com/gladiator.mkv',
        resumePositionSec: 900,
        durationSec: 7000,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                height: 162,
                child: ContinueWatchingCard(
                  item: sampleMovie,
                  onTap: () => resumed = true,
                  onPlayFromStart: () {},
                  onMoreInfo: () {},
                  onRemove: () => removed = true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Focus the card and open options via Context Menu key (Fire TV remote)
      final tvFocusEl = tester.element(find.byType(TvFocusable));
      FocusScope.of(tvFocusEl).nextFocus();
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.contextMenu);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();

      expect(find.text('Eliminar de continuar viendo'), findsOneWidget);

      // Select "Eliminar de continuar viendo" and simulate an orphan Select KeyUp
      // arriving on TvFocusable immediately after the menu closes
      await tester.tap(find.text('Eliminar de continuar viendo'));
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();

      expect(removed, isTrue);
      expect(resumed, isFalse);
    },
  );

  testWidgets(
    'QuickSearchOverlay Enter/submit moves focus to results list without auto-opening first item',
    (tester) async {
      VodItem? openedMovie;
      SeriesSummary? openedSeries;

      const movie = VodItem(
        id: 1,
        playlistId: 1,
        contentType: MediaContentType.movie,
        title: 'Juego de Tronos: La última guardia (2019)',
        cleanTitle: 'Juego de Tronos: La última guardia',
        normalizedTitle: 'juegodetronoslaultimaguardia',
        groupName: 'Documentales',
        streamUrl: 'https://example.com/got_doc.mkv',
        year: 2019,
      );
      const series = SeriesSummary(
        playlistId: 1,
        seriesName: 'Juego de Tronos',
        normalizedTitle: 'juegodetronos',
        groupName: 'HBO',
        seasonCount: 8,
        episodeCount: 73,
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: QuickSearchOverlay(
                searchOverride: (_) async => const UnifiedSearchResults(
                  movies: [movie],
                  series: [series],
                ),
                onOpenMovieDetail: (m) => openedMovie = m,
                onOpenSeriesDetail: (s) => openedSeries = s,
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Juego de Tronos');
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pumpAndSettle();

      expect(find.text('Juego de Tronos: La última guardia'), findsOneWidget);
      expect(find.text('Juego de Tronos'), findsWidgets);

      // Pressing Enter / "Siguiente" / "Buscar" in the TextField must NOT open the first result
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(openedMovie, isNull);
      expect(openedSeries, isNull);

      // Now navigate down to the second item (Series) and press Enter -> opens Series details
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(openedMovie, isNull);
      expect(openedSeries?.seriesName, 'Juego de Tronos');
    },
  );

  testWidgets(
    'ChannelEpgGuideDialog displays live and upcoming schedule and opens full guide',
    (tester) async {
      var openedFullGuide = false;
      final now = DateTime.now().toUtc();
      final liveStart = now.subtract(const Duration(minutes: 20));
      final liveEnd = now.add(const Duration(minutes: 40));
      final nextEnd = liveEnd.add(const Duration(minutes: 60));

      const channel = Channel(
        id: 1,
        playlistId: 1,
        channelNumber: 1,
        name: 'La 1 Full HD',
        normalizedName: 'la1',
        groupName: 'TDT España',
        streamUrl: 'https://example.com/la1_fhd.m3u8',
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: ChannelEpgGuideDialog(
                channel: channel,
                onOpenFullGuide: () => openedFullGuide = true,
                programsLoader: (_) async => [
                  EpgProgram(
                    epgChannelId: 'la1.es',
                    normalizedChannelKey: 'la1',
                    title: 'Telediario 1',
                    description: 'Informativo de mediodía',
                    startUtcMs: liveStart.millisecondsSinceEpoch,
                    endUtcMs: liveEnd.millisecondsSinceEpoch,
                  ),
                  EpgProgram(
                    epgChannelId: 'la1.es',
                    normalizedChannelKey: 'la1',
                    title: 'La Promesa',
                    description: 'Serie diaria de época',
                    startUtcMs: liveEnd.millisecondsSinceEpoch,
                    endUtcMs: nextEnd.millisecondsSinceEpoch,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('La 1 Full HD'), findsOneWidget);
      expect(find.text('FHD'), findsOneWidget);
      expect(find.text('EN DIRECTO'), findsOneWidget);
      expect(find.text('Telediario 1'), findsOneWidget);
      expect(find.text('La Promesa'), findsOneWidget);

      await tester.tap(find.text('Guía completa'));
      await tester.pumpAndSettle();
      expect(openedFullGuide, isTrue);
    },
  );

  test('Channel variants normalize, extract Full HD badge, and sort by quality', () {
    expect(ChannelNameNormalizer.normalize('ES: La 1 Full HD'), 'la1');
    expect(ChannelNameNormalizer.normalize('La 1 4K UHD'), 'la1');
    expect(ChannelNameNormalizer.normalize('La 1 HD'), 'la1');
    expect(ChannelNameNormalizer.normalize('La 1 SD'), 'la1');

    expect(ChannelNameNormalizer.extractBadgeFromName('La 1 Full HD'), 'FHD');
    expect(ChannelNameNormalizer.extractBadgeFromName('La 1 4K'), '4K');
    expect(ChannelNameNormalizer.extractBadgeFromName('La 1 HD'), 'HD');
    expect(ChannelNameNormalizer.extractBadgeFromName('La 1 SD'), 'SD');

    const variants = [
      Channel(
        id: 1,
        playlistId: 1,
        channelNumber: 10,
        name: 'La 1 SD',
        normalizedName: 'la1',
        groupName: 'TDT',
        streamUrl: 'https://example.com/la1_sd.m3u8',
      ),
      Channel(
        id: 2,
        playlistId: 1,
        channelNumber: 11,
        name: 'La 1 HD',
        normalizedName: 'la1',
        groupName: 'TDT',
        streamUrl: 'https://example.com/la1_hd.m3u8',
      ),
      Channel(
        id: 3,
        playlistId: 1,
        channelNumber: 12,
        name: 'La 1 Full HD',
        normalizedName: 'la1',
        groupName: 'TDT',
        streamUrl: 'https://example.com/la1_fhd.m3u8',
      ),
      Channel(
        id: 4,
        playlistId: 1,
        channelNumber: 13,
        name: 'La 1 4K',
        normalizedName: 'la1',
        groupName: 'TDT',
        streamUrl: 'https://example.com/la1_4k.m3u8',
      ),
      // Duplicate URL should be deduplicated
      Channel(
        id: 5,
        playlistId: 1,
        channelNumber: 14,
        name: 'La 1 Full HD Backup',
        normalizedName: 'la1',
        groupName: 'TDT',
        streamUrl: 'https://example.com/la1_fhd.m3u8',
      ),
    ];

    final sorted = AppDatabase.sortChannelVariants(variants);
    expect(sorted.map((c) => c.name).toList(), [
      'La 1 4K',
      'La 1 Full HD',
      'La 1 HD',
      'La 1 SD',
    ]);
  });

  testWidgets(
    'TvTextField opens text input via TV Select, re-requests keyboard on Select while editing, and exits cleanly on GoBack',
    (tester) async {
      final controller = TextEditingController(text: 'hola');
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(24),
              child: TvTextField(
                controller: controller,
                labelText: 'Correo',
                autofocus: true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Starts in navigation mode with no active text input client
      expect(find.byType(EditableText), findsNothing);
      tester.testTextInput.log.clear();

      // Press TV remote Select (DPAD_CENTER) -> enters edit mode, attaches client and shows keyboard
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();

      expect(find.byType(EditableText), findsOneWidget);
      expect(controller.selection, const TextSelection.collapsed(offset: 4));

      final methodsOnEnter =
          tester.testTextInput.log.map((c) => c.method).toList();
      final setClientIdx = methodsOnEnter.indexOf('TextInput.setClient');
      final setEditingIdx = methodsOnEnter.indexOf('TextInput.setEditingState');
      final showIdx = methodsOnEnter.indexOf('TextInput.show');
      expect(setClientIdx, greaterThanOrEqualTo(0));
      expect(setEditingIdx, greaterThan(setClientIdx));
      expect(showIdx, greaterThan(setClientIdx));

      // Pressing Select again while already editing (e.g., after dismissing Gboard with Back)
      // must keep edit mode open and re-request the soft keyboard.
      tester.testTextInput.log.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsOneWidget);
      expect(
        tester.testTextInput.log.any((c) => c.method == 'TextInput.show'),
        isTrue,
      );

      // Gamepad A button also re-requests keyboard while editing
      tester.testTextInput.log.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonA);
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsOneWidget);
      expect(
        tester.testTextInput.log.any((c) => c.method == 'TextInput.show'),
        isTrue,
      );

      // Typing text still works as expected
      await tester.enterText(find.byType(EditableText), 'hola@kroma.tv');
      expect(controller.text, 'hola@kroma.tv');

      // Pressing Android TV GoBack exits edit mode back to navigation mode cleanly
      await tester.sendKeyEvent(
        LogicalKeyboardKey.goBack,
        platform: 'android',
        physicalKey: PhysicalKeyboardKey.escape,
      );
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsNothing);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'TvTextFieldNav');

      // Re-entering and pressing Escape also exits edit mode back to navigation mode
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsNothing);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'TvTextFieldNav');
    },
  );

  testWidgets(
    'QuickSearchOverlay re-requests soft keyboard on TV Select while focused',
    (tester) async {
      var closed = false;

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: QuickSearchOverlay(
                searchOverride: (_) async => const UnifiedSearchResults(),
                onClose: () => closed = true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      tester.testTextInput.log.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();

      expect(closed, isFalse);
      expect(
        tester.testTextInput.log.any((c) => c.method == 'TextInput.show'),
        isTrue,
      );
    },
  );

  testWidgets(
    'TopHeaderBar horizontal navigation from Películas/Series reaches Ajustes and never bounces back to VOD',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      for (final section in [AppSection.movies, AppSection.series]) {
        final headerNode = FocusNode(debugLabel: 'HeaderBarGroup');
        final homeNode = FocusNode(debugLabel: 'HomeTab');
        final liveNode = FocusNode(debugLabel: 'LiveTab');
        final moviesNode = FocusNode(debugLabel: 'MoviesTab');
        final seriesNode = FocusNode(debugLabel: 'SeriesTab');
        final vodNode = FocusNode(debugLabel: 'VodBodyGroup');
        final vodFocusHandle = VodCatalogFocusHandle();

        final sampleMovie = VodItem(
          id: 1,
          playlistId: 1,
          contentType: MediaContentType.movie,
          title: 'Inception (2010)',
          cleanTitle: 'Inception',
          normalizedTitle: 'inception',
          groupName: 'Acción',
          year: 2010,
          streamUrl: 'http://example.com/1.mp4',
          canonicalGenre: 'Acción',
          platform: 'Netflix',
          rating: 8.8,
          imdbRating: 8.8,
        );
        final sampleSeries = SeriesSummary(
          playlistId: 1,
          seriesName: 'Chernobyl',
          normalizedTitle: 'chernobyl',
          groupName: 'Drama',
          canonicalGenre: 'Drama',
          platform: 'Max',
          year: 2019,
          rating: 9.4,
          imdbRating: 9.4,
          seasonCount: 1,
          episodeCount: 5,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kromaControllerProvider.overrideWith(
                () => _TestHeaderKromaController(
                  KromaAppState(
                    activeSection: section,
                    isGuideOpen: true,
                    isLoadingData: false,
                    moviesTotalCount: 1,
                    seriesTotalCount: 1,
                    visibleMovies: [sampleMovie],
                    visibleSeries: [sampleSeries],
                    movieHomeData: VodHomeData(
                      heroMovies: [sampleMovie],
                      topMovies: [sampleMovie],
                    ),
                    seriesHomeData: VodHomeData(
                      heroSeries: [sampleSeries],
                      topSeries: [sampleSeries],
                    ),
                  ),
                ),
              ),
              warpVpnProvider.overrideWith(_TestWarpVpnController.new),
              accountSyncProvider.overrideWith(_TestAccountSyncController.new),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: Scaffold(
                body: Column(
                  children: [
                    TopHeaderBar(
                      headerFocusNode: headerNode,
                      onHeaderKeyEvent: (node, event) {
                        if (event is! KeyDownEvent &&
                            event is! KeyRepeatEvent) {
                          return KeyEventResult.ignored;
                        }
                        final primary = FocusManager.instance.primaryFocus;
                        final tabResult = handleHeaderSectionTabKeyEvent(
                          event,
                          primaryFocus: primary,
                          homeTabNode: homeNode,
                          liveTabNode: liveNode,
                          moviesTabNode: moviesNode,
                          seriesTabNode: seriesNode,
                        );
                        if (tabResult == KeyEventResult.handled) {
                          return tabResult;
                        }
                        final horizontalResult = handleHeaderHorizontalKeyEvent(
                          event,
                          headerNode: node,
                          primaryFocus: primary,
                        );
                        if (horizontalResult == KeyEventResult.handled) {
                          return horizontalResult;
                        }
                        if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                          if (vodFocusHandle.focusHero()) {
                            return KeyEventResult.handled;
                          }
                        }
                        if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      homeTabFocusNode: homeNode,
                      liveTabFocusNode: liveNode,
                      moviesTabFocusNode: moviesNode,
                      seriesTabFocusNode: seriesNode,
                      onOpenPlaylists: () {},
                      onOpenSearch: () {},
                      onOpenShortcuts: () {},
                      onOpenVpnSettings: () {},
                      onOpenAccount: () {},
                      isOsFullscreen: false,
                      onToggleOsFullscreen: () {},
                    ),
                    Expanded(
                      child: Focus(
                        focusNode: vodNode,
                        canRequestFocus: false,
                        skipTraversal: true,
                        child: VodCatalogView(
                          isSeries: section == AppSection.series,
                          focusHandle: vodFocusHandle,
                          onOpenPlaylists: () {},
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Start inside Movies/Series hero, move up to TopHeaderBar
        expect(vodFocusHandle.focusHero(), isTrue);
        await tester.pumpAndSettle();
        expect(vodNode.hasFocus, isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        expect(headerNode.hasFocus, isTrue);
        expect(vodNode.hasFocus, isFalse);

        // Now place focus on active tab (Películas or Series) and navigate right to Ajustes
        final activeTabNode =
            section == AppSection.movies ? moviesNode : seriesNode;
        activeTabNode.requestFocus();
        await tester.pumpAndSettle();
        expect(activeTabNode.hasFocus, isTrue);

        final settingsIconFinder = find.byIcon(Icons.settings_outlined);
        expect(settingsIconFinder, findsOneWidget);
        final settingsElement = tester.element(settingsIconFinder);

        var reachedSettings = false;
        for (var i = 0; i < 12; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pumpAndSettle();
          expect(headerNode.hasFocus, isTrue);
          expect(vodNode.hasFocus, isFalse);

          final primary = FocusManager.instance.primaryFocus;
          if (primary != null &&
              primary.context != null &&
              Focus.of(settingsElement) == primary) {
            reachedSettings = true;
            break;
          }
        }
        expect(reachedSettings, isTrue);

        // Pressing arrowRight at Ajustes must keep focus on Ajustes (never leak to VOD)
        final settingsNode = FocusManager.instance.primaryFocus!;
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        expect(FocusManager.instance.primaryFocus, equals(settingsNode));
        expect(headerNode.hasFocus, isTrue);
        expect(vodNode.hasFocus, isFalse);

        // Navigating all the way back left must reach HomeTab (leftmost) and clamp there
        for (var i = 0; i < 12; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
          await tester.pumpAndSettle();
          expect(headerNode.hasFocus, isTrue);
          expect(vodNode.hasFocus, isFalse);
        }
        expect(homeNode.hasFocus, isTrue);

        headerNode.dispose();
        homeNode.dispose();
        liveNode.dispose();
        moviesNode.dispose();
        seriesNode.dispose();
        vodNode.dispose();
      }
    },
  );

  testWidgets(
    'Back (goBack/Escape/PopScope) from Películas/Series focuses active tab and arrowRight from Series reaches Ajustes without bouncing to VOD',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      for (final section in [AppSection.movies, AppSection.series]) {
          for (final backTrigger in ['goBack', 'escape', 'systemPop']) {
            final rootNode = FocusNode(debugLabel: 'PlayerRoot');
            final headerNode = FocusNode(debugLabel: 'HeaderBarGroup');
            final liveNode = FocusNode(debugLabel: 'LiveTab');
            final moviesNode = FocusNode(debugLabel: 'MoviesTab');
            final seriesNode = FocusNode(debugLabel: 'SeriesTab');
            final vodNode = FocusNode(debugLabel: 'VodBodyGroup');
            final vodFocusHandle = VodCatalogFocusHandle();

            void focusHeaderBar() {
              if (section == AppSection.movies) {
                moviesNode.requestFocus();
              } else {
                seriesNode.requestFocus();
              }
            }

            bool handleBackAction({required bool fromSystemBack}) {
              if (!headerNode.hasFocus) {
                focusHeaderBar();
                return true;
              }
              if (!fromSystemBack) {
                final descendants = vodNode.descendants
                    .where((n) => n.canRequestFocus && !n.skipTraversal)
                    .toList();
                if (descendants.isNotEmpty) {
                  descendants.first.requestFocus();
                }
                return true;
              }
              return true;
            }

            const sampleMovie = VodItem(
              id: 1,
              playlistId: 1,
              contentType: MediaContentType.movie,
              title: 'Inception (2010)',
              cleanTitle: 'Inception',
              normalizedTitle: 'inception',
              groupName: 'Acción',
              year: 2010,
              streamUrl: 'http://example.com/1.mp4',
              canonicalGenre: 'Acción',
              platform: 'Netflix',
              rating: 8.8,
              imdbRating: 8.8,
            );
            const sampleSeries = SeriesSummary(
              playlistId: 1,
              seriesName: 'Chernobyl',
              normalizedTitle: 'chernobyl',
              groupName: 'Drama',
              canonicalGenre: 'Drama',
              platform: 'Max',
              year: 2019,
              rating: 9.4,
              imdbRating: 9.4,
              seasonCount: 1,
              episodeCount: 5,
            );

            await tester.pumpWidget(
              ProviderScope(
                overrides: [
                  kromaControllerProvider.overrideWith(
                    () => _TestHeaderKromaController(
                      KromaAppState(
                        activeSection: section,
                        isGuideOpen: true,
                        isLoadingData: false,
                        moviesTotalCount: 1,
                        seriesTotalCount: 1,
                        visibleMovies: const [sampleMovie],
                        visibleSeries: const [sampleSeries],
                        movieHomeData: const VodHomeData(
                          heroMovies: [sampleMovie],
                          topMovies: [sampleMovie],
                        ),
                        seriesHomeData: const VodHomeData(
                          heroSeries: [sampleSeries],
                          topSeries: [sampleSeries],
                        ),
                      ),
                    ),
                  ),
                  warpVpnProvider.overrideWith(_TestWarpVpnController.new),
                  accountSyncProvider
                      .overrideWith(_TestAccountSyncController.new),
                ],
                child: MaterialApp(
                  theme: AppTheme.dark(),
                  home: PopScope(
                    canPop: false,
                    onPopInvokedWithResult: (didPop, _) {
                      if (!didPop) {
                        handleBackAction(fromSystemBack: true);
                      }
                    },
                    child: Focus(
                      focusNode: rootNode,
                      skipTraversal: true,
                      onKeyEvent: (_, event) {
                        if (event is! KeyDownEvent &&
                            event is! KeyRepeatEvent) {
                          return KeyEventResult.ignored;
                        }
                        final key = event.logicalKey;
                        final isBack = key == LogicalKeyboardKey.escape ||
                            key == LogicalKeyboardKey.goBack;
                        if (isBack && event is KeyDownEvent) {
                          return handleBackAction(
                            fromSystemBack: key == LogicalKeyboardKey.goBack,
                          )
                              ? KeyEventResult.handled
                              : KeyEventResult.ignored;
                        }
                        if (!vodNode.hasFocus &&
                            !headerNode.hasFocus &&
                            (key == LogicalKeyboardKey.arrowDown ||
                                key == LogicalKeyboardKey.arrowUp ||
                                key == LogicalKeyboardKey.arrowLeft ||
                                key == LogicalKeyboardKey.arrowRight)) {
                          if (vodFocusHandle.focusHero()) {
                            return KeyEventResult.handled;
                          }
                        }
                        return KeyEventResult.ignored;
                      },
                      child: Scaffold(
                        body: Column(
                          children: [
                            TopHeaderBar(
                              headerFocusNode: headerNode,
                              onHeaderKeyEvent: (node, event) {
                                if (event is! KeyDownEvent &&
                                    event is! KeyRepeatEvent) {
                                  return KeyEventResult.ignored;
                                }
                                final primary =
                                    FocusManager.instance.primaryFocus;
                                final tabResult =
                                    handleHeaderSectionTabKeyEvent(
                                  event,
                                  primaryFocus: primary,
                                  liveTabNode: liveNode,
                                  moviesTabNode: moviesNode,
                                  seriesTabNode: seriesNode,
                                );
                                if (tabResult == KeyEventResult.handled) {
                                  return tabResult;
                                }
                                final horizontalResult =
                                    handleHeaderHorizontalKeyEvent(
                                  event,
                                  headerNode: node,
                                  primaryFocus: primary,
                                );
                                if (horizontalResult ==
                                    KeyEventResult.handled) {
                                  return horizontalResult;
                                }
                                if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowDown &&
                                    vodFocusHandle.focusHero()) {
                                  return KeyEventResult.handled;
                                }
                                if (event.logicalKey ==
                                    LogicalKeyboardKey.arrowUp) {
                                  return KeyEventResult.handled;
                                }
                                return KeyEventResult.ignored;
                              },
                              liveTabFocusNode: liveNode,
                              moviesTabFocusNode: moviesNode,
                              seriesTabFocusNode: seriesNode,
                              onOpenPlaylists: () {},
                              onOpenSearch: () {},
                              onOpenShortcuts: () {},
                              onOpenVpnSettings: () {},
                              onOpenAccount: () {},
                              isOsFullscreen: false,
                              onToggleOsFullscreen: () {},
                            ),
                            Expanded(
                              child: Focus(
                                focusNode: vodNode,
                                canRequestFocus: false,
                                skipTraversal: true,
                                child: VodCatalogView(
                                  isSeries: section == AppSection.series,
                                  focusHandle: vodFocusHandle,
                                  onOpenPlaylists: () {},
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            await tester.pumpAndSettle();

            // 1. Focus inside Movies/Series catalog (Hero -> down into Top 25 shelf)
            expect(vodFocusHandle.focusHero(), isTrue);
            await tester.pumpAndSettle();
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
            await tester.pumpAndSettle();
            expect(vodNode.hasFocus, isTrue);
            expect(headerNode.hasFocus, isFalse);

            // 2. Press Back (goBack / Escape / Android system pop) to jump to TopHeaderBar
            if (backTrigger == 'goBack') {
              await tester.sendKeyEvent(
                LogicalKeyboardKey.goBack,
                platform: 'android',
                physicalKey: PhysicalKeyboardKey.escape,
              );
            } else if (backTrigger == 'escape') {
              await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            } else {
              await tester.binding.handlePopRoute();
            }
            await tester.pumpAndSettle();

            final expectedTab =
                section == AppSection.movies ? moviesNode : seriesNode;
            expect(headerNode.hasFocus, isTrue);
            expect(vodNode.hasFocus, isFalse);
            expect(expectedTab.hasFocus, isTrue);

            // 3. If on Movies, arrowRight moves to Series first
            if (section == AppSection.movies) {
              await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
              await tester.pumpAndSettle();
              expect(seriesNode.hasFocus, isTrue);
              expect(vodNode.hasFocus, isFalse);
            }

            // 4. From Series, pressing arrowRight repeatedly must cross the spacer
            //    and reach Ajustes without ever bouncing back to Movies/Series VOD.
            final settingsIconFinder = find.byIcon(Icons.settings_outlined);
            expect(settingsIconFinder, findsOneWidget);
            final settingsElement = tester.element(settingsIconFinder);

            var reachedSettings = false;
            for (var i = 0; i < 12; i++) {
              await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
              await tester.pumpAndSettle();
              expect(headerNode.hasFocus, isTrue);
              expect(vodNode.hasFocus, isFalse);

              final primary = FocusManager.instance.primaryFocus;
              if (primary != null &&
                  primary.context != null &&
                  Focus.of(settingsElement) == primary) {
                reachedSettings = true;
                break;
              }
            }
            expect(reachedSettings, isTrue);

            // Extra arrowRight at Ajustes stays clamped inside header
            final settingsNode = FocusManager.instance.primaryFocus!;
            await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
            await tester.pumpAndSettle();
            expect(FocusManager.instance.primaryFocus, equals(settingsNode));
            expect(headerNode.hasFocus, isTrue);
            expect(vodNode.hasFocus, isFalse);

            rootNode.dispose();
            headerNode.dispose();
            liveNode.dispose();
            moviesNode.dispose();
            seriesNode.dispose();
            vodNode.dispose();
          }
        }
    },
  );
}

class _TestHeaderKromaController extends KromaController {
  final KromaAppState _initial;
  _TestHeaderKromaController(this._initial);

  @override
  KromaAppState build() => _initial;
}

class _TestWarpVpnController extends WarpVpnController {
  @override
  WarpVpnSnapshot build() => const WarpVpnSnapshot();
}

class _TestAccountSyncController extends AccountSyncNotifier {
  @override
  AccountSyncSnapshot build() => const AccountSyncSnapshot();
}
