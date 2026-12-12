import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../l10n/app_localizations.dart';

/// BookOrbit's reading statuses, in the server's order.
const bookOrbitReadStatuses = [
  'unread',
  'want_to_read',
  'reading',
  'on_hold',
  'rereading',
  'read',
  'skimmed',
  'abandoned',
  'not_interested',
];

/// Statuses the fork leaves out of pickers and filters to save space
/// (Hads never uses Skimmed). A book that already has one keeps it.
const hiddenReadStatuses = {'skimmed'};

/// [bookOrbitReadStatuses] to offer, without the hidden ones unless they
/// are in [keep] (the book's status, or a filter already chosen).
List<String> pickableReadStatuses({Iterable<String?> keep = const []}) => [
      for (final s in bookOrbitReadStatuses)
        if (!hiddenReadStatuses.contains(s) || keep.contains(s)) s,
    ];

String readStatusLabel(AppLocalizations l, String s) => switch (s) {
      'want_to_read' => l.readStatusWantToRead,
      'reading' => l.readStatusReading,
      'on_hold' => l.readStatusOnHold,
      'rereading' => l.readStatusRereading,
      'read' => l.readStatusRead,
      'skimmed' => l.readStatusSkimmed,
      'abandoned' => l.readStatusAbandoned,
      'not_interested' => l.readStatusNotInterested,
      _ => l.readStatusUnread,
    };

// The website's icons (Lucide), so a status looks the same in both.
IconData readStatusIcon(String s) => switch (s) {
      'want_to_read' => LucideIcons.bookMarked,
      'reading' => LucideIcons.bookOpen,
      'on_hold' => LucideIcons.pause,
      'rereading' => LucideIcons.rotateCcw,
      'read' => LucideIcons.bookCheck,
      'skimmed' => LucideIcons.scanLine,
      'abandoned' => LucideIcons.bookX,
      'not_interested' => LucideIcons.ban,
      _ => LucideIcons.book,
    };
