import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../widgets/guide_clips.dart';
import '../../widgets/guide_mocks.dart';

/// A part of the tour, such as "Add" or "Back up".
class GuideSection {
  final String name;
  final IconData icon;

  const GuideSection(this.name, this.icon);
}

/// One page of the tour. In [body], words between *stars* are button or
/// screen names and are shown in bold. Titles stay within five words and
/// bodies within two short lines; [visual] is a looping clip (or a still
/// mock) of the simplified screen.
class GuideStep {
  final GuideSection section;
  final String title;
  final String body;
  final Widget Function() visual;

  const GuideStep(this.section, this.title, this.body, this.visual);
}

const _add = GuideSection('Add', LucideIcons.plus);
const _find = GuideSection('Find', LucideIcons.search);
const _list = GuideSection('Your list', LucideIcons.list);
const _use = GuideSection('Use', LucideIcons.fileText);
const _share = GuideSection('Share', Icons.share_rounded);
const _organise = GuideSection('Organise', LucideIcons.tag);
const _backup = GuideSection('Back up', LucideIcons.archive);
const _link = GuideSection('Browser link', LucideIcons.monitorSmartphone);
const _security = GuideSection('Security', LucideIcons.shieldCheck);

const guideSections = [
  _add,
  _find,
  _list,
  _use,
  _share,
  _organise,
  _backup,
  _link,
  _security,
];

final List<GuideStep> guideSteps = [
  // Add
  GuideStep(
    _add,
    'Add a document',
    'Tap *+*, then *Auto* to scan it or *Manual* to type it in.',
    () => const MockAddChoice(),
  ),
  GuideStep(
    _add,
    'Let Auto fill it in',
    'Scan it, or pick a photo or PDF. Check what fills in, then tap *Save*.',
    () => const GuideScanClip(),
  ),

  // Find
  GuideStep(
    _find,
    'Search',
    'Type a name, a word or a few digits in the search bar.',
    () => const MockSearch(),
  ),
  GuideStep(
    _find,
    'Filter and sort',
    'Tap the funnel to show only some documents, or to sort by *Expiring soon*.',
    () => const GuideFilterClip(),
  ),

  // Your list
  GuideStep(
    _list,
    'Swipe right to copy',
    '*Copy* copies the main number. *Share* sends the document to an app.',
    () => const GuideSwipeClip(),
  ),
  GuideStep(
    _list,
    'Swipe left to edit',
    'Swipe left for *Edit* and *Delete*. Deleted by mistake? Tap *Undo*.',
    () => const GuideSwipeClip(toRight: false),
  ),
  GuideStep(
    _list,
    'Every action in ⋮',
    'Tap ⋮ on a document for all its actions, like *Add to favorites*.',
    () => const MockSheet(
      title: 'Passport',
      items: [
        (Icons.copy_rounded, 'Copy'),
        (Icons.share_rounded, 'Share'),
        (Icons.edit_outlined, 'Edit'),
        (Icons.star_outline_rounded, 'Add to favorites'),
        (Icons.delete_outline_rounded, 'Delete'),
      ],
      highlight: 3,
    ),
  ),
  GuideStep(
    _list,
    'Select several',
    'Press and hold a document, tap others, then share, favorite or delete them.',
    () => const MockSelectDocs(),
  ),

  // Use
  GuideStep(
    _use,
    'Open a document',
    'Swipe through its pages at the top. Tap a page to see it full size.',
    () => const MockPages(),
  ),
  GuideStep(
    _use,
    'Tap a field to copy',
    'The copy is wiped from the clipboard after 30 seconds.',
    () => const GuideCopyFieldClip(),
  ),
  GuideStep(
    _use,
    'Pick fields to send',
    'Press and hold a field, tap others, then *Copy*, *Share* or *Send to computer*.',
    () => const MockFieldSelect(),
  ),
  GuideStep(
    _use,
    'Show it at a counter',
    'Tap ⋮, then *Present*. To leave, press and hold, then unlock.',
    () => const GuidePresentClip(),
  ),

  // Share
  GuideStep(
    _share,
    'Share only what\'s needed',
    'Tap ⋮, then *Share*. Tick just the text, photos or PDF to send.',
    () => const MockShareSheet(),
  ),
  GuideStep(
    _share,
    'Black out private parts',
    'Tap *Mask* and drag over a number. Only the shared copy changes.',
    () => const GuideMaskShareClip(),
  ),
  GuideStep(
    _share,
    'Make a PDF',
    'Tap ⋮, then *Export as PDF*: the pages and details in one file.',
    () => const MockPdf(),
  ),

  // Organise
  GuideStep(
    _organise,
    'Tags and favorites',
    'Add *Tags* like Travel or Bills when you edit. Tap the star to favorite.',
    () => const MockTags(),
  ),
  GuideStep(
    _organise,
    'Never miss an expiry',
    'Under *Dates*, set the *Expiry date* and a *Reminder*.',
    () => const MockDates(),
  ),
  GuideStep(
    _organise,
    'Papers for your family',
    'Choose who it *Belongs to*. Tap a name at the top to see theirs.',
    () => const MockPeople(),
  ),

  // Back up
  GuideStep(
    _backup,
    'Make a backup',
    '*Settings* › *Backup and restore*: pick a password, tap *Create backup*.',
    () => const GuideBackupClip(),
  ),
  GuideStep(
    _backup,
    'Restore on a new phone',
    'Pick the file and type its password. Without it, nobody can open it.',
    () => const MockBackup(restore: true),
  ),
  GuideStep(
    _backup,
    'Automatic backups',
    'Turn on *Automatic backups* and pick a folder. Fresh backups land there.',
    () => const MockAutoBackup(),
  ),

  // Browser link
  GuideStep(
    _link,
    'Pair your computer',
    'Add the Vauleto Link extension. In *Settings* › *Browser link*, scan its code.',
    () => const GuideLinkClip(pairing: true),
  ),
  GuideStep(
    _link,
    'Send fields to websites',
    'Copy fields over Wi-Fi while unlocked. *Use while locked* adds a PIN.',
    () => const GuideLinkClip(),
  ),

  // Security
  GuideStep(
    _security,
    'Locks when you leave',
    'Open it with your fingerprint or PIN. Change when in *Lock after leaving*.',
    () => const GuideUnlockClip(),
  ),
  GuideStep(
    _security,
    'Private by design',
    'Encrypted on this phone. No account, no cloud, nothing uploaded.',
    () => const GuideWelcomeClip(),
  ),
];
