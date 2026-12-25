import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../widgets/guide_mocks.dart';

/// A part of the tour, such as "Add" or "Back up".
class GuideSection {
  final String name;
  final IconData icon;

  const GuideSection(this.name, this.icon);
}

/// One page of the tour. In [body], words between *stars* are button or
/// screen names and are shown in bold.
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

const guideSections = [_add, _find, _list, _use, _share, _organise, _backup, _link, _security];

final List<GuideStep> guideSteps = [
  // Add
  GuideStep(
    _add,
    'Add a document',
    'Tap *Add* at the bottom of the screen. Choose *Auto* to scan it, or *Manual* to type it in yourself.',
    () => const MockAddChoice(),
  ),
  GuideStep(
    _add,
    'Let Auto fill it in',
    'Use the camera, or pick a photo or PDF. Vauleto fills in the name, the fields and the expiry date. '
        'It also reads the code on passports and the barcode on ID cards. Check it over and tap *Save*.',
    () => const MockScan(),
  ),

  // Find
  GuideStep(
    _find,
    'Search',
    'Type in the search bar at the top: a name, a word or a few digits of a number.',
    () => const MockSearch(),
  ),
  GuideStep(
    _find,
    'Filter and sort',
    'Tap the funnel at the top, next to Settings, to show only some documents, or to change the order, '
        'for example *Expiring soon* first.',
    () => const MockFilterSort(),
  ),

  // Your list
  GuideStep(
    _list,
    'Swipe right to copy or share',
    'Swipe a document to the right. *Copy* copies its main number; *Share* sends it to an app you choose.',
    () => const MockSwipeCard(toRight: true),
  ),
  GuideStep(
    _list,
    'Swipe left to edit or delete',
    'Swipe to the left for *Edit* and *Delete*. Deleted something by mistake? Tap *Undo* straight away.',
    () => const MockSwipeCard(toRight: false),
  ),
  GuideStep(
    _list,
    'Press and hold for everything',
    'Press and hold a document to see all its actions in one place, including *Add to favorites*.',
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

  // Use
  GuideStep(
    _use,
    'Open a document',
    'Tap a document to open it. Its pages are at the top: swipe to flip through them, and tap one to see it full size.',
    () => const MockPages(),
  ),
  GuideStep(
    _use,
    'Tap a field to copy it',
    'Tap any field to copy it. To keep it private, the copy is wiped from the clipboard after 30 seconds.',
    () => const MockCopyField(),
  ),
  GuideStep(
    _use,
    'Press and hold a field for more',
    'Press and hold a field to *Copy value*, *Share field*, or *Send to computer* when a browser is linked.',
    () => const MockFieldMenu(),
  ),
  GuideStep(
    _use,
    'Show it to someone',
    'At a counter or a hotel desk, open the ⋮ menu at the top and tap *Present*. The document fills the screen, bright and large. '
        'To leave, press and hold, then use your fingerprint or PIN, so nobody can look through your other documents.',
    () => const MockPresent(),
  ),

  // Share
  GuideStep(
    _share,
    'Share only what you need',
    'In a document, tap ⋮ and then *Share*. Tick just the parts to send: the text, some photos, or a PDF.',
    () => const MockShareSheet(),
  ),
  GuideStep(
    _share,
    'Black out private parts',
    'Tap *Mask* next to a photo and drag over anything you want hidden, like a number. '
        'Only the shared copy is changed; your original stays as it is.',
    () => const MockMask(),
  ),
  GuideStep(
    _share,
    'Make a PDF',
    'Tap ⋮ and then *Export as PDF* to turn the pages, plus a page of details, into one tidy file.',
    () => const MockPdf(),
  ),

  // Organise
  GuideStep(
    _organise,
    'Tags and favorites',
    'When you edit a document, add *Tags* such as Travel or Bills. Tap the star to add it to your favorites.',
    () => const MockTags(),
  ),
  GuideStep(
    _organise,
    'Never miss an expiry date',
    'Under *Dates*, set the *Expiry date* and a *Reminder*. Vauleto reminds you in time, '
        'and the list shows what is expiring soon.',
    () => const MockDates(),
  ),
  GuideStep(
    _organise,
    'Keep papers for your family',
    'Under *Belongs to*, choose who a document is for. Tap a name at the top of the list to see only their documents.',
    () => const MockPeople(),
  ),

  // Back up
  GuideStep(
    _backup,
    'Make a backup',
    'Your documents live only on this phone, so keep a backup. Go to *Settings*, then *Backup and restore*. '
        'Choose a backup password, tap *Create backup*, and save the file somewhere safe.',
    () => const MockBackup(),
  ),
  GuideStep(
    _backup,
    'Restore on a new phone',
    'Open *Restore*, choose the backup file and type its backup password. Without that password, nobody can open the file, not even you.',
    () => const MockBackup(restore: true),
  ),
  GuideStep(
    _backup,
    'Automatic backups',
    'Turn on *Automatic backups* and choose a folder. Vauleto then saves a fresh backup there by itself.',
    () => const MockAutoBackup(),
  ),

  // Browser link
  GuideStep(
    _link,
    'Pair your computer',
    'Install the Vauleto Link extension in Chrome or Firefox and choose *Pair with phone*. On the phone, go to '
        '*Settings*, then *Browser link*, turn it on, tap *Pair a browser* and scan the code. That\'s all: the '
        'extension finds your phone and connects by itself.',
    () => const MockBrowserLink(pairing: true),
  ),
  GuideStep(
    _link,
    'Copy to your computer',
    'Open the extension to copy fields and scans straight into a website. It reconnects by itself while Vauleto '
        'is unlocked; your phone shows when it does, with *Disconnect*. To use it while Vauleto is locked, turn on '
        '*Use while locked* for that browser and choose a PIN: you type it in the extension, and your phone '
        'shows each use.',
    () => const MockBrowserLink(),
  ),

  // Security
  GuideStep(
    _security,
    'Unlock with your fingerprint',
    'Vauleto opens with your fingerprint or PIN, and locks again when you leave the app. '
        'You can choose when in *Settings*, under *Lock after leaving*.',
    () => const MockUnlock(),
  ),
  GuideStep(
    _security,
    'Private by design',
    'Everything is encrypted on this phone. Only your fingerprint or PIN can open it. '
        'There is no account and no cloud, and nothing is uploaded.',
    () => const MockPrivacy(),
  ),
];
