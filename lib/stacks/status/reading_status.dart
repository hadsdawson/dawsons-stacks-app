import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../providers/auth_provider.dart';
import '../../providers/library_provider.dart';
import '../../services/api_service.dart';
import '../../services/audio_player_service.dart';
import '../../services/chromecast_service.dart';
import '../../services/download_service.dart';
import '../../services/ebook_cache.dart';
import '../../services/narration_service.dart';
import '../../services/progress_sync_service.dart';
import '../../services/user_account_service.dart';
import '../../utils/read_status.dart';
import '../../widgets/absorbing_card.dart';
import '../../widgets/adaptive_modal.dart';
import '../../widgets/overlay_toast.dart';
import '../site_icons.dart';

/// Each status's own color, the website's (Tailwind's violet-500, blue-500,
/// amber-500, fuchsia-500, emerald-500, cyan-500, rose-400, zinc-500), so a
/// status looks the same in both. The player's buttons darken them on a
/// light theme.
Color readStatusColor(String status) => switch (status) {
      'want_to_read' => const Color(0xFF8E51FF),
      'reading' => const Color(0xFF2B7FFF),
      'on_hold' => const Color(0xFFFE9A00),
      'rereading' => const Color(0xFFE12AFB),
      'read' => const Color(0xFF00BC7D),
      'skimmed' => const Color(0xFF00B8DB),
      'abandoned' => const Color(0xFFFF637E),
      'not_interested' => const Color(0xFF71717B),
      _ => const Color(0xFF9F9FA9),
    };

bool isFinishedStatus(String status) => status == 'read' || status == 'skimmed';

/// Statuses set or seen in this run of the app, by account and book id, so
/// book details and the player's Status button agree without reloading the
/// book, and another account on the phone never sees them.
class ReadStatusMemory {
  ReadStatusMemory._();

  static final ValueNotifier<Map<String, String>> known = ValueNotifier(const {});

  @visibleForTesting
  static String Function() accountSource = () => UserAccountService().activeScopeKey;

  static String accountKey() => accountSource();

  static String? of(String itemId, {String? account}) =>
      known.value['${account ?? accountKey()}|$itemId'];

  static final Map<String, int> _saves = {};
  static final Map<String, int> _phoneSaves = {};
  static final Map<String, int> _picks = {};

  /// Counts the statuses saved for a book (not ones only fetched), and fresh
  /// ones taken in with [fresh], so a reload can tell that a newer one came
  /// in while it ran even if it ended on the same value.
  static int saves(String itemId, {String? account}) => _saves['${account ?? accountKey()}|$itemId'] ?? 0;

  /// Counts the statuses saved on this phone and fresh ones, which library
  /// covers show over the status their list came with.
  static int phoneSaves(String itemId, {String? account}) => _phoneSaves['${account ?? accountKey()}|$itemId'] ?? 0;

  /// Counts only the statuses picked on this phone, not fetched ones, fresh
  /// or not, so a write can tell that a newer pick came in while it ran.
  static int picks(String itemId, {String? account}) => _picks['${account ?? accountKey()}|$itemId'] ?? 0;

  /// Remembers [status] for a book. A [fetched] one was only seen, unless it
  /// is also [fresh]: just asked of the server, so newer than a load that
  /// started before it and than the library list's copy.
  static void remember(String itemId, String status, {String? account, bool fetched = false, bool fresh = false}) {
    final key = '${account ?? accountKey()}|$itemId';
    if (!fetched || fresh) {
      _saves[key] = (_saves[key] ?? 0) + 1;
      _phoneSaves[key] = (_phoneSaves[key] ?? 0) + 1;
    }
    if (!fetched) _picks[key] = (_picks[key] ?? 0) + 1;
    if (known.value[key] == status) {
      // The value is the same, but covers now show it over their list's.
      if (fresh) known.value = {...known.value};
      return;
    }
    known.value = {...known.value, key: status};
  }

  /// After a Mark Not Finished: the server has the book as Reading, unless
  /// the finish was just taken back, and then the status it went back to is
  /// already remembered here.
  static void unfinished(String itemId, {String? account}) {
    final known = of(itemId, account: account);
    if (known != null && isFinishedStatus(known)) remember(itemId, 'reading', account: account);
  }

  /// Drops what is known of a book, so the next look asks the server.
  static void forget(String itemId, {String? account}) {
    final key = '${account ?? accountKey()}|$itemId';
    // Counted even with nothing known, so a look that started before this
    // does not bring back what it saw then.
    _saves[key] = (_saves[key] ?? 0) + 1;
    _phoneSaves[key] = (_phoneSaves[key] ?? 0) + 1;
    _picks[key] = (_picks[key] ?? 0) + 1;
    if (!known.value.containsKey(key)) return;
    known.value = {...known.value}..remove(key);
  }

  @visibleForTesting
  static void clear() {
    known.value = const {};
    _saves.clear();
    _phoneSaves.clear();
    _picks.clear();
  }
}

/// The list of every status, with a check by [current]. Returns the one
/// picked, or null when dismissed.
Future<String?> showReadStatusPicker(BuildContext context, String current) {
  final l = AppLocalizations.of(context)!;
  return showAdaptiveActionMenu<String>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      final tt = Theme.of(ctx).textTheme;
      return SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: EdgeInsets.fromLTRB(24, ModalSurface.isDesktopOf(ctx) ? 20 : 0, 24, 4),
              child: Text(l.readStatusTitle, style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(l.readStatusHint, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ),
            for (final s in pickableReadStatuses(keep: [current]))
              ListTile(
                key: ValueKey('read-status-option-$s'),
                leading: Icon(readStatusIcon(s), color: s == current ? readStatusInk(ctx, s) : null),
                title: Text(readStatusLabel(l, s)),
                trailing: s == current ? Icon(SiteIcons.check, color: cs.primary) : null,
                onTap: () => Navigator.pop(ctx, s),
              ),
          ]),
        ),
      );
    },
  );
}

/// Book details' status pick. Finished goes through [markFinished], which
/// also moves the spot to the end; leaving Finished goes through
/// [markNotFinished] first, which leaves the book Reading. Returns the status
/// still to save, or null when there is nothing left to do.
Future<String?> chooseReadStatus(
  BuildContext context,
  String current, {
  required Future<void> Function() markFinished,
  required Future<bool> Function() markNotFinished,
}) async {
  final picked = await showReadStatusPicker(context, current);
  // Abandoned again redoes its clean-up, in case the first one was cut short.
  if (picked == null || (picked == current && picked != 'abandoned')) return null;
  if (picked == 'read') {
    await markFinished();
    return null;
  }
  if (current == 'read' && !isFinishedStatus(picked)) {
    if (!await markNotFinished()) return null;
  }
  return picked;
}

/// The status color as text or an icon on the theme's own background: as is
/// on a dark theme, darkened on a light one so it stays readable.
Color readStatusInk(BuildContext context, String status) {
  final c = readStatusColor(status);
  if (Theme.of(context).brightness == Brightness.dark) return c;
  return Color.lerp(c, Colors.black, 0.45)!;
}

/// A colored tag for the corner of a book's cover, like a library sticker.
class ReadStatusCoverTag extends StatelessWidget {
  final String status;
  final bool busy;
  final VoidCallback? onTap;

  const ReadStatusCoverTag({super.key, required this.status, this.busy = false, this.onTap});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final fill = readStatusColor(status);
    const ink = Color(0xFF1B1514);
    return Semantics(
      button: true,
      label: '${l.readStatusTitle}: ${readStatusLabel(l, status)}',
      excludeSemantics: true,
      child: Material(
        color: fill.withValues(alpha: 0.94),
        shape: const StadiumBorder(),
        elevation: 2,
        shadowColor: Colors.black54,
        child: InkWell(
          key: const ValueKey('read-status-cover-tag'),
          customBorder: const StadiumBorder(),
          onTap: busy ? null : onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (busy)
                const SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2, color: ink))
              else
                Icon(readStatusIcon(status), size: 14, color: ink),
              const SizedBox(width: 5),
              Text(readStatusLabel(l, status),
                  style: const TextStyle(color: ink, fontSize: 12, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The status an undone Abandoned goes back to, or null when there is none:
/// the status was not known, or Abandoned was picked again. Leaving Finished
/// for Abandoned goes through Mark Not Finished first, so that goes back to
/// Reading.
String? statusBeforeAbandon(String current) => switch (current) {
      '' || 'abandoned' => null,
      'read' => 'reading',
      _ => current,
    };

/// What abandoning a book on the phone does besides the status: the book
/// stops if it is playing here or casting, leaves Now Playing, and its
/// download is deleted, with a toast that says what was done and undoes it
/// when tapped. Made before the status is saved, so it still runs if the
/// screen it came from has closed.
class AbandonCleanup {
  final LibraryProvider lib;
  final NavigatorState? navigator;

  /// For Undo: the server to save and download from, and the status to go
  /// back to. Without both the toast only says what was done.
  final ApiService? api;
  final String? previous;

  /// Told the status an Undo went back to, for a screen that shows its own
  /// copy of the book.
  final void Function(String status)? onUndone;

  /// The account Abandoned is being saved for: made before the save, so an
  /// account that signs in while it runs is never the one undone.
  final String account = ReadStatusMemory.accountKey();

  AbandonCleanup(this.lib, this.navigator, {this.api, this.previous, this.onUndone});

  /// [current] is the status the book had when Abandoned was picked.
  factory AbandonCleanup.of(BuildContext context, {String current = '', void Function(String status)? onUndone}) =>
      AbandonCleanup(
        context.read<LibraryProvider>(),
        Navigator.maybeOf(context, rootNavigator: true),
        api: context.read<AuthProvider>().apiService,
        previous: statusBeforeAbandon(current),
        onUndone: onUndone,
      );

  /// Starts a deleted download again, and says whether it could.
  @visibleForTesting
  static Future<bool> Function(ApiService api, DownloadInfo info) startDownload = restoreDownload;

  Future<void> run(String itemId) async {
    final player = AudioPlayerService();
    final cast = ChromecastService();
    final downloads = DownloadService();
    final wasListed = lib.isOnAbsorbingList(itemId);
    final hadDownload = downloads.isDownloaded(itemId) || downloads.isDownloading(itemId);
    final download = hadDownload ? downloads.getInfo(itemId) : null;
    // Counted now, right after Abandoned was saved: any pick after it, even
    // Abandoned again, makes this run's Undo stale.
    final picks = ReadStatusMemory.picks(itemId, account: account);
    debugPrint('[Stacks] abandoned $itemId: nowPlaying=$wasListed download=$hadDownload');

    unawaited(_stopCast(cast, itemId));
    if (player.currentItemId == itemId) {
      await player.pause();
      // Another book may have started while pausing.
      if (player.currentItemId == itemId) await player.stop();
    }
    if (wasListed) {
      await closeRouteAndSettle(AbsorbingCard.liftedRoute(itemId));
      await lib.removeFromAbsorbing(itemId);
    }
    if (hadDownload) await downloads.deleteDownload(itemId, byUser: true);

    final message = abandonedToastText(removed: wasListed, deleted: hadDownload);
    if (message == null) return;
    final api = this.api;
    final back = previous;
    if (api == null || back == null) {
      showNavigatorOverlayToast(navigator, message, icon: SiteIcons.bookX);
      return;
    }
    showNavigatorOverlayToast(
      navigator,
      '$message. Tap to undo',
      icon: SiteIcons.bookX,
      onTap: () =>
          unawaited(undo(itemId, api, back, account: account, relist: wasListed, download: download, picks: picks)),
    );
  }

  /// Takes an Abandoned back: the status returns to [back], the book to Now
  /// Playing when [relist], and [download] starts again. Listening progress
  /// was never touched, so the book picks up where it was. [picks] is the
  /// book's pick count from when Abandoned was saved.
  @visibleForTesting
  Future<void> undo(
    String itemId,
    ApiService api,
    String back, {
    required String account,
    required bool relist,
    DownloadInfo? download,
    int? picks,
  }) async {
    // A status picked since, or another account signed in, wins over the undo.
    bool current() => ReadStatusMemory.accountKey() == account;
    if (!current() || ReadStatusMemory.of(itemId, account: account) != 'abandoned') return;
    final picksNow = ReadStatusMemory.picks(itemId, account: account);
    if (picks != null && picksNow != picks) return;
    if (!await api.setReadStatus(itemId, back)) {
      showNavigatorOverlayToast(
        navigator,
        "Couldn't undo. Tap to try again",
        icon: SiteIcons.circleAlert,
        onTap: () => unawaited(
            undo(itemId, api, back, account: account, relist: relist, download: download, picks: picks)),
      );
      return;
    }
    // So does one picked while the undo was being saved.
    if (ReadStatusMemory.picks(itemId, account: account) != picksNow) return;
    // The save went through for this account, whoever is signed in by now;
    // the rest is only for the account that asked.
    ReadStatusMemory.remember(itemId, back, account: account);
    if (!current()) return;
    onUndone?.call(back);
    if (relist) await lib.addToAbsorbing(itemId);
    if (!current()) return;
    final downloading = download != null && await _restarted(api, download);
    unawaited(lib.refresh());
    showNavigatorOverlayToast(
        navigator,
        abandonUndoneToastText(
          relisted: relist,
          downloading: downloading,
          downloadFailed: download != null && !downloading,
          ebook: download != null && isEbookOnlyDownload(download),
        ),
        icon: SiteIcons.rotateCcw);
  }

  static Future<bool> _restarted(ApiService api, DownloadInfo download) async {
    try {
      return await startDownload(api, download);
    } catch (e) {
      debugPrint('[Stacks] undo abandoned ${download.itemId}: download not started: $e');
      return false;
    }
  }
}

/// True for a book kept for offline reading with no audio: its download is
/// only the ebook, which the audiobook download cannot bring back.
bool isEbookOnlyDownload(DownloadInfo info) => info.status == DownloadStatus.downloaded && info.localPaths.isEmpty;

/// Starts [info]'s download again after it was deleted, and says whether it
/// did: an audiobook through the usual download, which can refuse (Wi-Fi
/// only, say), and an ebook-only book by keeping its ebook for offline again.
/// The ebook is waited for, so a transfer that fails is not called a download.
/// It is filed under whoever is signed in when it ends, so one that ends
/// after another account signed in, or after the book was marked Abandoned
/// again, is taken off again.
Future<bool> restoreDownload(
  ApiService api,
  DownloadInfo info, {
  Future<String?> Function(ApiService api, DownloadInfo info) downloadAudio = _downloadAudio,
  Future<void> Function(ApiService api, DownloadInfo info, Map<String, dynamic> ebook) fetchEbook = _fetchEbook,
  Future<void> Function(ApiService api, DownloadInfo info, Map<String, dynamic> item) keepEbook = _keepEbook,
  Future<void> Function(String itemId) dropEbook = _dropEbook,
}) async {
  if (!isEbookOnlyDownload(info)) return await downloadAudio(api, info) == null;
  final account = ReadStatusMemory.accountKey();
  bool switched() =>
      ReadStatusMemory.accountKey() != account || ReadStatusMemory.of(info.itemId, account: account) == 'abandoned';
  final item = await api.getLibraryItem(info.itemId);
  final ebook = resolveEbookFile(item);
  if (item == null || ebook == null || switched()) return false;
  await fetchEbook(api, info, ebook);
  if (switched()) return false;
  await keepEbook(api, info, item);
  if (!switched()) return true;
  await dropEbook(info.itemId);
  return false;
}

Future<String?> _downloadAudio(ApiService api, DownloadInfo info) => DownloadService().downloadItem(
      api: api,
      itemId: info.itemId,
      title: info.title ?? '',
      author: info.author,
      coverUrl: info.coverUrl,
      libraryId: info.libraryId,
    );

Future<void> _fetchEbook(ApiService api, DownloadInfo info, Map<String, dynamic> ebook) =>
    NarrationService.instance.readerFile(api, info.itemId, ebook, info.title ?? '');

Future<void> _keepEbook(ApiService api, DownloadInfo info, Map<String, dynamic> item) =>
    DownloadService().registerEbookDownload(api: api, itemId: info.itemId, item: item, libraryId: info.libraryId);

Future<void> _dropEbook(String itemId) => DownloadService().deleteDownload(itemId, skipStopCheck: true);

Future<void> _stopCast(ChromecastService cast, String itemId) async {
  if (cast.castingItemId != itemId) return;
  if (cast.isCasting) return cast.stopCasting();
  if (!cast.isReconnecting) return;
  // The cast device keeps playing while the phone reconnects, and a stop sent
  // now goes nowhere: pause it the moment the link is back, then stop it if
  // it is still this book.
  final paused = await cast.pauseNowOrOnReconnect();
  if (paused && cast.castingItemId == itemId && cast.isConnected) await cast.stopCasting();
}

/// Closes [route] with anything open on top of it, and waits until it has
/// finished closing.
Future<void> closeRouteAndSettle(ModalRoute<void>? route,
    {Duration timeout = const Duration(seconds: 2)}) async {
  if (route == null) return;
  final nav = route.navigator;
  if (nav != null && route.isActive) {
    nav.popUntil((r) => r == route);
    if (route.isCurrent) nav.pop();
  }
  final animation = route.animation;
  if (animation == null || animation.isDismissed) return;
  final done = Completer<void>();
  void onStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !done.isCompleted) done.complete();
  }
  animation.addStatusListener(onStatus);
  try {
    await done.future.timeout(timeout, onTimeout: () {});
  } finally {
    animation.removeStatusListener(onStatus);
  }
}

/// A copy of a loaded book with its status set to [status].
Map<String, dynamic> itemWithReadStatus(Map<String, dynamic> item, String status) {
  final bo = Map<String, dynamic>.from((item['bookOrbit'] as Map?) ?? const {});
  bo['readStatus'] = {...?(bo['readStatus'] as Map?)?.cast<String, dynamic>(), 'status': status};
  return {...item, 'bookOrbit': bo};
}

/// Applies a reloaded book's status, unless a newer one was saved while it
/// loaded ([savesBefore] is [ReadStatusMemory.saves] when the load started):
/// then the newer one is kept, in memory and in the returned book.
Map<String, dynamic> keepNewerReadStatus(
    String itemId, Map<String, dynamic> item, String account, int savesBefore) {
  final known = ReadStatusMemory.of(itemId, account: account);
  if (ReadStatusMemory.saves(itemId, account: account) != savesBefore) {
    return known == null ? item : itemWithReadStatus(item, known);
  }
  final fetched = ((item['bookOrbit'] as Map?)?['readStatus'] as Map?)?['status'];
  if (fetched is String) ReadStatusMemory.remember(itemId, fetched, account: account, fetched: true);
  return item;
}

/// A finish that failed to save waits to be sent on the next sync. A newer
/// status the server took replaces it, so it must not go out afterwards and
/// mark the book Finished again. Other unsent listening progress is kept.
Future<void> dropPendingFinish(String itemId) async {
  final sync = ProgressSyncService();
  if (!await sync.hasPendingSync(itemId)) return;
  final local = await sync.getLocal(itemId);
  if (local?['isFinished'] == true) await sync.deleteLocal(itemId);
}

@visibleForTesting
String abandonUndoneToastText({
  required bool relisted,
  required bool downloading,
  bool downloadFailed = false,
  bool ebook = false,
}) {
  final what = relisted ? 'Back on Now Playing' : 'Status put back';
  if (downloading) return ebook ? '$what, and its ebook is saved for offline again' : '$what, and downloading again';
  if (!downloadFailed) return what;
  return ebook ? "$what. Couldn't save its ebook for offline again" : "$what. Couldn't start the download again";
}

@visibleForTesting
String? abandonedToastText({required bool removed, required bool deleted}) {
  if (removed && deleted) return 'Abandoned: removed from Now Playing and deleted the download';
  if (removed) return 'Abandoned: removed from Now Playing';
  if (deleted) return 'Abandoned: deleted the download';
  return null;
}
