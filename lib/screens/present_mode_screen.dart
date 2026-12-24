import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/vault_entry.dart';
import '../providers/vault_provider.dart';
import '../security/biometric_service.dart';
import '../security/display_control.dart';
import '../services/document_pages.dart';
import '../widgets/document_widgets.dart';
import '../widgets/page_indicator.dart';

/// Shows one document to someone else (a counter, a hotel desk, a
/// checkpoint): full screen on black, brightness up, screen kept on, pages
/// swipeable and zoomable. Leaving needs the owner's fingerprint or PIN, so
/// a phone handed over can't be browsed back into the vault. If the vault
/// locks meanwhile (app sent to the background), present mode closes.
class PresentModeScreen extends ConsumerStatefulWidget {
  final VaultEntry entry;
  const PresentModeScreen._(this.entry);

  static Future<void> open(BuildContext context, VaultEntry entry) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => PresentModeScreen._(entry),
      ),
    );
  }

  @override
  ConsumerState<PresentModeScreen> createState() => _PresentModeScreenState();
}

class _PresentModeScreenState extends ConsumerState<PresentModeScreen> with WidgetsBindingObserver {
  late VaultEntry _entry = widget.entry;
  EntryPages? _pages;
  bool _pagesFailed = false;

  final _pageController = PageController();
  int _current = 0;
  bool _zoomed = false;

  bool _authing = false;
  bool _leaving = false;
  bool _landscape = false;

  bool _dim = false;
  Timer? _dimTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _applyPresent();
    _loadPages();
    _wake();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _dimTimer?.cancel();
    _pageController.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(const []);
    DisplayControl.exitPresent();
    super.dispose();
  }

  void _applyPresent() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    DisplayControl.enterPresent();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The fingerprint prompt or a trip away can bring the bars back.
    if (state == AppLifecycleState.resumed && !_leaving) _applyPresent();
  }

  Future<void> _loadPages() async {
    if (_entry.resolvedAttachments.isEmpty) return;
    final cached = DocumentPages.cachedForEntry(_entry);
    if (cached != null) {
      setState(() => _pages = cached);
      return;
    }
    try {
      final pages = await DocumentPages.forEntry(_entry);
      if (mounted) setState(() => _pages = pages);
    } catch (_) {
      if (mounted) setState(() => _pagesFailed = true);
    }
  }

  /// Shows the controls fully, then dims them after a few seconds.
  void _wake() {
    _dimTimer?.cancel();
    if (_dim) setState(() => _dim = false);
    _dimTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _dim = true);
    });
  }

  Future<void> _requestExit() async {
    if (_authing || _leaving) return;
    _authing = true;
    HapticFeedback.mediumImpact();
    final ok = await BiometricService.authenticate(reason: 'Confirm it\'s you to leave present mode');
    _authing = false;
    if (!mounted) return;
    if (ok) {
      _leave();
    } else {
      _applyPresent();
    }
  }

  void _leave() {
    if (_leaving || !mounted) return;
    _leaving = true;
    Navigator.of(context).pop();
  }

  void _toggleRotation() {
    _wake();
    setState(() => _landscape = !_landscape);
    SystemChrome.setPreferredOrientations(
      _landscape
          ? const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
          : const [],
    );
  }

  void _hint() {
    _wake();
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(const SnackBar(
        content: Text('Press and hold to exit'),
        duration: Duration(seconds: 2),
      ));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<VaultState>(vaultProvider, (prev, next) {
      if (prev?.isAppUnlocked == true && !next.isAppUnlocked) {
        _leave();
        return;
      }
      // Attachments still being decrypted when present mode opened.
      if (!_entry.attachmentsLoaded) {
        final latest = next.entries.where((e) => e.id == _entry.id).firstOrNull;
        if (latest != null && latest.attachmentsLoaded) {
          setState(() => _entry = latest);
          _loadPages();
        }
      }
    });

    final hasAttachments = _entry.resolvedAttachments.isNotEmpty;
    final Widget body;
    if (hasAttachments && !_pagesFailed) {
      body = _pages == null ? const _Spinner() : _buildPages(_pages!);
    } else if (!hasAttachments && !_entry.attachmentsLoaded) {
      body = const _Spinner();
    } else {
      body = _FieldsView(entry: _entry);
    }

    final count = _pages?.length ?? 0;
    final opacity = _dim ? 0.3 : 0.85;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _requestExit();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => _wake(),
          child: Stack(
            fit: StackFit.expand,
            children: [
              body,
              SafeArea(
                child: AnimatedOpacity(
                  opacity: opacity,
                  duration: const Duration(milliseconds: 300),
                  child: Stack(
                    children: [
                      Align(
                        alignment: Alignment.topRight,
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: IconButton(
                            tooltip: _landscape ? 'Follow device rotation' : 'Landscape',
                            onPressed: _toggleRotation,
                            style: IconButton.styleFrom(backgroundColor: Colors.white12),
                            icon: Icon(
                              _landscape ? Icons.screen_lock_rotation_rounded : Icons.screen_rotation_rounded,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                      Align(
                        alignment: Alignment.bottomCenter,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Same indicator as the detail header and viewer.
                              if (count > 1) ...[
                                PageIndicator(count: count, current: _current, onDark: true),
                                const SizedBox(height: 12),
                              ],
                              GestureDetector(
                                onTap: _hint,
                                onLongPress: _requestExit,
                                child: const _Pill(
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.lock_rounded, color: Colors.white, size: 16),
                                      SizedBox(width: 8),
                                      Text('Hold to exit', style: _pillText),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPages(EntryPages pages) {
    if (pages.isEmpty) return _FieldsView(entry: _entry);
    return PageView.builder(
      controller: _pageController,
      physics: _zoomed ? const NeverScrollableScrollPhysics() : const PageScrollPhysics(),
      itemCount: pages.length,
      onPageChanged: (i) => setState(() {
        _current = i;
        _zoomed = false;
      }),
      itemBuilder: (_, i) => _ZoomablePage(
        key: ValueKey(i),
        pages: pages,
        index: i,
        onZoomChanged: (z) {
          if (z != _zoomed) setState(() => _zoomed = z);
        },
      ),
    );
  }
}

const _pillText = TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600);

class _Pill extends StatelessWidget {
  final Widget child;
  const _Pill({required this.child});

  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: BoxDecoration(color: Colors.white12, borderRadius: BorderRadius.circular(20)),
        child: Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10), child: child),
      );
}

class _Spinner extends StatelessWidget {
  const _Spinner();

  @override
  Widget build(BuildContext context) =>
      const Center(child: CircularProgressIndicator(color: Colors.white70));
}

/// One page, drawn on demand, pinch- and double-tap-zoomable.
class _ZoomablePage extends StatefulWidget {
  final EntryPages pages;
  final int index;
  final ValueChanged<bool> onZoomChanged;

  const _ZoomablePage({super.key, required this.pages, required this.index, required this.onZoomChanged});

  @override
  State<_ZoomablePage> createState() => _ZoomablePageState();
}

class _ZoomablePageState extends State<_ZoomablePage> {
  final _transform = TransformationController();
  DocPage? _page;
  bool _failed = false;
  Offset _tapAt = Offset.zero;

  @override
  void initState() {
    super.initState();
    _page = widget.pages.cachedAt(widget.index);
    if (_page == null) {
      widget.pages.load(widget.index).then((p) {
        if (!mounted) return;
        setState(() {
          _page = p;
          _failed = p == null;
        });
      }, onError: (_) {
        if (mounted) setState(() => _failed = true);
      });
    }
  }

  @override
  void dispose() {
    _transform.dispose();
    super.dispose();
  }

  bool get _isZoomed => _transform.value.getMaxScaleOnAxis() > 1.01;

  void _toggleZoom() {
    if (_isZoomed) {
      _transform.value = Matrix4.identity();
    } else {
      const s = 2.5;
      _transform.value = Matrix4.identity()
        ..translateByDouble(-_tapAt.dx * (s - 1), -_tapAt.dy * (s - 1), 0, 1)
        ..scaleByDouble(s, s, 1, 1);
    }
    widget.onZoomChanged(_isZoomed);
  }

  @override
  Widget build(BuildContext context) {
    final page = _page;
    if (page == null) {
      return _failed
          ? const Center(child: Text('This page can\'t be shown', style: TextStyle(color: Colors.white70)))
          : const _Spinner();
    }
    return GestureDetector(
      onDoubleTapDown: (d) => _tapAt = d.localPosition,
      onDoubleTap: _toggleZoom,
      child: InteractiveViewer(
        transformationController: _transform,
        minScale: 1,
        maxScale: 6,
        onInteractionEnd: (_) => widget.onZoomChanged(_isZoomed),
        child: SizedBox.expand(
          child: Image.memory(page.bytes, fit: BoxFit.contain, gaplessPlayback: true),
        ),
      ),
    );
  }
}

/// For documents without photos or PDFs: the name and main fields in type
/// big enough to read across a counter.
class _FieldsView extends StatelessWidget {
  final VaultEntry entry;
  const _FieldsView({required this.entry});

  @override
  Widget build(BuildContext context) {
    final primary = primaryField(entry);
    final others = documentFields(entry)
        .where((f) =>
            f.value.trim().isNotEmpty &&
            f.value.length <= 60 &&
            !(primary != null && f.label == primary.label && f.value == primary.value))
        .take(6)
        .toList();

    Widget label(String text, double size) => Text(
          text.toUpperCase(),
          textAlign: TextAlign.center,
          style: TextStyle(color: Colors.white60, fontSize: size, letterSpacing: 1.5, fontWeight: FontWeight.w600),
        );

    Widget value(String text, double size) => FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white, fontSize: size, fontWeight: FontWeight.bold, letterSpacing: 1.5),
          ),
        );

    return SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 72, 24, 96),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                entry.rootKey,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 28, fontWeight: FontWeight.w600),
              ),
              if (primary != null) ...[
                const SizedBox(height: 32),
                if (primary.label.isNotEmpty) label(primary.label, 18),
                const SizedBox(height: 8),
                value(primary.value, 72),
              ],
              for (final f in others) ...[
                const SizedBox(height: 28),
                if (f.label.isNotEmpty) label(f.label, 15),
                const SizedBox(height: 4),
                value(f.value, 40),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
