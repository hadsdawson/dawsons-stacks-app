import 'dart:convert';

import 'package:absorb/l10n/app_localizations.dart';
import 'package:absorb/services/api_service.dart';
import 'package:absorb/services/player_settings.dart';
import 'package:absorb/stacks/site_icons.dart';
import 'package:absorb/stacks/status/reading_status.dart';
import 'package:absorb/utils/read_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget host(Widget child, {Brightness brightness = Brightness.dark}) => MaterialApp(
      theme: ThemeData(brightness: brightness),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  setUp(ReadStatusMemory.clear);

  test('every status has its own website color', () {
    expect(bookOrbitReadStatuses.map(readStatusColor).toSet(), hasLength(bookOrbitReadStatuses.length));
    expect(readStatusColor('reading'), const Color(0xFF2B7FFF));
  });

  test('finished statuses', () {
    expect(isFinishedStatus('read'), isTrue);
    expect(isFinishedStatus('skimmed'), isTrue);
    expect(isFinishedStatus('abandoned'), isFalse);
  });

  test('an undone Abandoned goes back to the status before it', () {
    expect(statusBeforeAbandon('on_hold'), 'on_hold');
    expect(statusBeforeAbandon('unread'), 'unread');
    expect(statusBeforeAbandon('read'), 'reading', reason: 'Mark Not Finished ran first');
    expect(statusBeforeAbandon('skimmed'), 'skimmed');
    expect(statusBeforeAbandon('abandoned'), isNull);
    expect(statusBeforeAbandon(''), isNull);
    expect(abandonUndoneToastText(relisted: true, downloading: true), 'Back on Now Playing, and downloading again');
    expect(abandonUndoneToastText(relisted: true, downloading: false), 'Back on Now Playing');
    expect(abandonUndoneToastText(relisted: false, downloading: true), 'Status put back, and downloading again');
    expect(abandonUndoneToastText(relisted: false, downloading: false), 'Status put back');
    expect(abandonUndoneToastText(relisted: true, downloading: false, downloadFailed: true),
        "Back on Now Playing. Couldn't start the download again");
    expect(abandonUndoneToastText(relisted: false, downloading: true, ebook: true),
        'Status put back, and its ebook is saved for offline again');
    expect(abandonUndoneToastText(relisted: false, downloading: false, downloadFailed: true, ebook: true),
        "Status put back. Couldn't save its ebook for offline again");
  });

  test('abandoning says only what it did', () {
    expect(abandonedToastText(removed: true, deleted: true),
        'Abandoned: removed from Now Playing and deleted the download');
    expect(abandonedToastText(removed: true, deleted: false), 'Abandoned: removed from Now Playing');
    expect(abandonedToastText(removed: false, deleted: true), 'Abandoned: deleted the download');
    expect(abandonedToastText(removed: false, deleted: false), isNull);
  });

  test('status memory tells listeners about changes only', () {
    var calls = 0;
    void listener() => calls++;
    ReadStatusMemory.known.addListener(listener);
    ReadStatusMemory.remember('7', 'reading');
    ReadStatusMemory.remember('7', 'reading');
    ReadStatusMemory.remember('7', 'on_hold');
    ReadStatusMemory.known.removeListener(listener);
    expect(calls, 2);
    expect(ReadStatusMemory.of('7'), 'on_hold');
    expect(ReadStatusMemory.of('8'), isNull);
  });

  testWidgets('the cover tag shows the status and opens on tap', (tester) async {
    var taps = 0;
    await tester.pumpWidget(host(ReadStatusCoverTag(status: 'on_hold', onTap: () => taps++)));
    expect(find.text('On Hold'), findsOneWidget);
    expect(find.byIcon(readStatusIcon('on_hold')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('read-status-cover-tag')));
    expect(taps, 1);
  });

  testWidgets('a busy cover tag ignores taps', (tester) async {
    var taps = 0;
    await tester.pumpWidget(host(ReadStatusCoverTag(status: 'reading', busy: true, onTap: () => taps++)));
    await tester.tap(find.byKey(const ValueKey('read-status-cover-tag')));
    expect(taps, 0);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('status ink darkens on a light theme', (tester) async {
    final seen = <Brightness, Color>{};
    for (final b in Brightness.values) {
      await tester.pumpWidget(Theme(
        data: ThemeData(brightness: b),
        child: Builder(builder: (c) {
          seen[b] = readStatusInk(c, 'reading');
          return const SizedBox();
        }),
      ));
    }
    expect(seen[Brightness.dark], readStatusColor('reading'));
    expect(seen[Brightness.light]!.computeLuminance(), lessThan(seen[Brightness.dark]!.computeLuminance()));
  });

  testWidgets('the picker lists every status but Skimmed and returns the pick', (tester) async {
    String? picked;
    await tester.pumpWidget(host(Builder(
      builder: (c) => TextButton(
        onPressed: () async => picked = await showReadStatusPicker(c, 'reading'),
        child: const Text('open'),
      ),
    )));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    for (final s in bookOrbitReadStatuses) {
      expect(find.byKey(ValueKey('read-status-option-$s'), skipOffstage: false), s == 'skimmed' ? findsNothing : findsOneWidget);
    }
    expect(find.byIcon(SiteIcons.check), findsOneWidget);
    await tester.ensureVisible(find.text('Abandoned'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abandoned'));
    await tester.pumpAndSettle();
    expect(picked, 'abandoned');
  });

  testWidgets('the picker still lists Skimmed for a skimmed book', (tester) async {
    await tester.pumpWidget(host(Builder(
      builder: (c) => TextButton(
        onPressed: () => showReadStatusPicker(c, 'skimmed'),
        child: const Text('open'),
      ),
    )));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('read-status-option-skimmed'), skipOffstage: false), findsOneWidget);
  });

  test('the Status button joins a saved button order up front', () async {
    SharedPreferences.setMockInitialValues({
      'card_button_order': ['speed', 'chapters', 'sleep'],
    });
    final order = await PlayerSettings.getCardButtonOrder();
    expect(order.first, 'readstatus');
    expect(order.sublist(1, 4), ['speed', 'chapters', 'sleep']);
  });

  test('a moved Status button stays where it was put', () async {
    SharedPreferences.setMockInitialValues({
      'card_button_order': ['speed', 'readstatus', 'chapters'],
    });
    final order = await PlayerSettings.getCardButtonOrder();
    expect(order.sublist(0, 3), ['speed', 'readstatus', 'chapters']);
  });

  test('the server status, or unread when there is none', () async {
    final mock = MockClient((req) async {
      final body = req.url.path.endsWith('/books/7')
          ? {'id': 7, 'readStatus': {'status': 'on_hold'}}
          : {'id': 8, 'readStatus': null};
      return http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});
    });
    final api = BookOrbitApiService(baseUrl: 'http://orbit.test', token: '', httpClient: mock);
    expect(await api.stacksReadStatus('7'), 'on_hold');
    expect(await api.stacksReadStatus('8'), 'unread');
  });

  test('itemWithReadStatus sets the status on a copy and keeps the rest', () {
    final item = {
      'id': '7',
      'bookOrbit': {
        'readStatus': {'status': 'abandoned', 'startedAt': 'x'},
        'rating': 8,
      },
    };
    final out = itemWithReadStatus(item, 'on_hold');
    expect(out['bookOrbit'], {
      'readStatus': {'status': 'on_hold', 'startedAt': 'x'},
      'rating': 8,
    });
    expect((item['bookOrbit'] as Map)['readStatus'], {'status': 'abandoned', 'startedAt': 'x'});
    expect(itemWithReadStatus({'id': '7'}, 'reading')['bookOrbit'], {
      'readStatus': {'status': 'reading'},
    });
  });

  group('keepNewerReadStatus', () {
    Map<String, dynamic> book(String status) => {
          'id': '7',
          'bookOrbit': {'readStatus': {'status': status}},
        };

    test('takes the reloaded status when nothing newer was saved', () {
      final out = keepNewerReadStatus('7', book('reading'), 'a', 0);
      expect(ReadStatusMemory.of('7', account: 'a'), 'reading');
      expect(out['bookOrbit']['readStatus']['status'], 'reading');
    });

    test('keeps a status saved while the reload ran', () {
      ReadStatusMemory.remember('7', 'reading', account: 'a');
      final before = ReadStatusMemory.saves('7', account: 'a');
      ReadStatusMemory.remember('7', 'on_hold', account: 'a');
      final out = keepNewerReadStatus('7', book('reading'), 'a', before);
      expect(ReadStatusMemory.of('7', account: 'a'), 'on_hold');
      expect(out['bookOrbit']['readStatus']['status'], 'on_hold');
    });

    test('an overlapping reload is not mistaken for a save', () {
      final before = ReadStatusMemory.saves('7', account: 'a');
      keepNewerReadStatus('7', book('reading'), 'a', before);
      final out = keepNewerReadStatus('7', book('on_hold'), 'a', before);
      expect(ReadStatusMemory.of('7', account: 'a'), 'on_hold');
      expect(out['bookOrbit']['readStatus']['status'], 'on_hold');
    });

    test('keeps saves that end on the starting status', () {
      ReadStatusMemory.remember('7', 'reading', account: 'a');
      final before = ReadStatusMemory.saves('7', account: 'a');
      ReadStatusMemory.remember('7', 'abandoned', account: 'a');
      ReadStatusMemory.remember('7', 'reading', account: 'a');
      final out = keepNewerReadStatus('7', book('on_hold'), 'a', before);
      expect(ReadStatusMemory.of('7', account: 'a'), 'reading');
      expect(out['bookOrbit']['readStatus']['status'], 'reading');
    });
  });

  test('an unfinish elsewhere turns a remembered Finished into Reading', () {
    ReadStatusMemory.accountSource = () => 'a';
    ReadStatusMemory.remember('7', 'read');
    ReadStatusMemory.unfinished('7');
    expect(ReadStatusMemory.of('7'), 'reading');
    ReadStatusMemory.remember('8', 'on_hold');
    ReadStatusMemory.unfinished('8');
    expect(ReadStatusMemory.of('8'), 'on_hold');
  });

  group('closeRouteAndSettle', () {
    Future<(NavigatorState, PageRoute<void>)> openPlayer(WidgetTester tester) async {
      final key = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(navigatorKey: key, home: const Text('home')));
      final route = MaterialPageRoute<void>(builder: (_) => const Text('player'));
      key.currentState!.push(route);
      await tester.pumpAndSettle();
      return (key.currentState!, route);
    }

    testWidgets('closes the player and what is on top, then waits for it to go', (tester) async {
      final (nav, route) = await openPlayer(tester);
      nav.push(MaterialPageRoute<void>(builder: (_) => const Text('details')));
      await tester.pumpAndSettle();

      var settled = false;
      closeRouteAndSettle(route).then((_) => settled = true);
      await tester.pump();
      expect(settled, isFalse);
      await tester.pumpAndSettle();
      expect(settled, isTrue);
      expect(find.text('home'), findsOneWidget);
      expect(find.text('player'), findsNothing);
      expect(find.text('details'), findsNothing);
    });

    testWidgets('waits for a player that is already closing', (tester) async {
      final (nav, route) = await openPlayer(tester);
      nav.pop();
      var settled = false;
      closeRouteAndSettle(route).then((_) => settled = true);
      await tester.pump();
      expect(settled, isFalse);
      await tester.pumpAndSettle();
      expect(settled, isTrue);
      expect(find.text('home'), findsOneWidget);
    });

    test('does nothing without a player', () async {
      await closeRouteAndSettle(null);
    });
  });

  test('a load from before a forget does not bring the old status back', () {
    ReadStatusMemory.accountSource = () => 'a';
    final before = ReadStatusMemory.saves('9', account: 'a');
    ReadStatusMemory.forget('9', account: 'a');
    keepNewerReadStatus('9', {'bookOrbit': {'readStatus': {'status': 'read'}}}, 'a', before);
    expect(ReadStatusMemory.of('9', account: 'a'), isNull);
  });
}
