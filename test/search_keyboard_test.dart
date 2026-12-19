import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kroma_tv/core/theme/app_theme.dart';
import 'package:kroma_tv/core/widgets/tv_focusable.dart';
import 'package:kroma_tv/data/db/app_database.dart';
import 'package:kroma_tv/data/models/vod_item.dart';
import 'package:kroma_tv/features/player_screen/widgets/quick_search_overlay.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'QuickSearchOverlay takes input focus and attaches the soft keyboard on open',
    (tester) async {
      String? searched;

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: Stack(
                children: [
                  Focus(
                    autofocus: true,
                    debugLabel: 'Backdrop',
                    child: const SizedBox.expand(),
                  ),
                  QuickSearchOverlay(
                    searchOverride: (q) async {
                      searched = q;
                      return const UnifiedSearchResults();
                    },
                    onClose: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(FocusManager.instance.primaryFocus?.debugLabel, 'QuickSearchInput');
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.focusNode?.hasFocus, isTrue);

      final methods = tester.testTextInput.log.map((c) => c.method).toList();
      expect(methods, contains('TextInput.setClient'));
      expect(methods, contains('TextInput.show'));

      await tester.enterText(find.byType(TextField), 'matrix');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();

      expect(field.controller?.text, 'matrix');
      expect(searched, 'matrix');
    },
  );

  testWidgets(
    'D-pad navigates input to results and back while preserving query and reopening keyboard',
    (tester) async {
      final queries = <String>[];
      const movie = VodItem(
        id: 7,
        playlistId: 1,
        contentType: MediaContentType.movie,
        title: 'Origen (2010)',
        cleanTitle: 'Origen',
        normalizedTitle: 'origen',
        groupName: 'Cine',
        streamUrl: 'https://example.com/origen.mkv',
        year: 2010,
      );

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: QuickSearchOverlay(
                searchOverride: (q) async {
                  queries.add(q);
                  return const UnifiedSearchResults(movies: [movie]);
                },
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'origen');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(find.text('Origen'), findsOneWidget);

      tester.testTextInput.log.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(
        tester.testTextInput.log.any((c) => c.method == 'TextInput.show'),
        isTrue,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'QuickSearchResults');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'QuickSearchInput');
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        'origen',
      );

      await tester.enterText(find.byType(TextField), 'origen 2');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(queries.last, 'origen 2');
    },
  );

  testWidgets(
    'Opening search from a focused TV button moves focus into the input and requests keyboard',
    (tester) async {
      var open = false;

      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: AppTheme.dark(),
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) => Stack(
                  children: [
                    if (!open)
                      TvFocusable(
                        autofocus: true,
                        onTap: () => setState(() => open = true),
                        builder: (context, highlighted, focused) => const Padding(
                          padding: EdgeInsets.all(24),
                          child: Text('Abrir búsqueda'),
                        ),
                      ),
                    if (open)
                      QuickSearchOverlay(
                        searchOverride: (_) async =>
                            const UnifiedSearchResults(),
                        onClose: () => setState(() => open = false),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      tester.testTextInput.log.clear();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();

      expect(open, isTrue);
      expect(find.byType(QuickSearchOverlay), findsOneWidget);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'QuickSearchInput');
      expect(
        tester.testTextInput.log.any((c) => c.method == 'TextInput.show'),
        isTrue,
      );

      await tester.enterText(find.byType(TextField), 'matrix');
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        'matrix',
      );
    },
  );
}
