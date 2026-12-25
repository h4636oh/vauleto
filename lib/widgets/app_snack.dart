// The app's one toast style. Colours come from the theme's snackBarTheme
// (AppTheme.build): a floating inverse-surface bar, text and icons in
// onInverseSurface, the action in inversePrimary, all at least 4.5:1. Use
// these helpers instead of building SnackBars by hand so an icon never
// picks up a colour meant for the page (e.g. primary on the inverse surface).
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

typedef AppSnackController = ScaffoldFeatureController<SnackBar, SnackBarClosedReason>;

/// A toast in the app's style: [text], an optional leading [icon], and an
/// optional action ([actionLabel] + [onAction]). Toasts with an action still
/// go away on their own after [duration].
SnackBar appSnackBar(
  String text, {
  IconData? icon,
  String? actionLabel,
  VoidCallback? onAction,
  Duration duration = const Duration(seconds: 4),
}) {
  final hasAction = actionLabel != null && onAction != null;
  return SnackBar(
    content: _AppSnackContent(text: text, icon: icon),
    duration: duration,
    persist: false,
    action: hasAction ? SnackBarAction(label: actionLabel, onPressed: onAction) : null,
  );
}

/// Replaces any toast on screen with [appSnackBar]. Null without a
/// ScaffoldMessenger above [context].
AppSnackController? showAppSnack(
  BuildContext context,
  String text, {
  IconData? icon,
  String? actionLabel,
  VoidCallback? onAction,
  Duration duration = const Duration(seconds: 4),
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return null;
  return showAppSnackOn(messenger, text, icon: icon, actionLabel: actionLabel, onAction: onAction, duration: duration);
}

/// [showAppSnack] for a messenger looked up before an async gap.
AppSnackController showAppSnackOn(
  ScaffoldMessengerState messenger,
  String text, {
  IconData? icon,
  String? actionLabel,
  VoidCallback? onAction,
  Duration duration = const Duration(seconds: 4),
}) {
  messenger.hideCurrentSnackBar();
  return messenger.showSnackBar(
    appSnackBar(text, icon: icon, actionLabel: actionLabel, onAction: onAction, duration: duration),
  );
}

class _AppSnackContent extends StatelessWidget {
  const _AppSnackContent({required this.text, this.icon});
  final String text;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    if (icon == null) return Text(text);
    // Built inside the bar, so this is the page's theme: the icon takes the
    // bar's text colour, never the page's icon colour.
    final colour = AppTheme.snackColors(Theme.of(context).colorScheme).text;
    return Row(
      children: [
        Icon(icon, size: 20, color: colour),
        const SizedBox(width: 12),
        Expanded(child: Text(text)),
      ],
    );
  }
}
