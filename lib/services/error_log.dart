// A local log of errors and crashes, for beta testers to send to the
// developer if they choose. Nothing is ever sent by the app: the log stays in
// the app's private files until the user shares it from Settings › Error log.
//
// Privacy: an error message can quote whatever the code was working on, and
// in a vault that may be a document. So only a few things are kept (time,
// app version, where it came from, the error's type, a cleaned and shortened
// message and the stack trace of code locations) and the message goes
// through [ErrorLog.sanitizeMessage] before it is written: see
// [ErrorLog.privacyRules] for what is removed.
//
// The file is not encrypted: errors before unlock (or a crash that stops the
// app) could not be written with the vault key, which is only in memory while
// unlocked. It is in app-private storage, excluded from Android backups and
// from Vauleto's own backups, and only viewable from Settings (behind
// unlock).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../lifecycle/app_lifecycle_manager.dart';
import 'temp_files.dart';

/// Where an error was caught.
enum ErrorSource {
  /// FlutterError.onError: building, layout, painting, gestures.
  flutter('Flutter framework'),

  /// PlatformDispatcher.onError: an uncaught error in async code.
  async('Uncaught async error'),

  /// runZonedGuarded around the app.
  zone('Uncaught error'),

  /// The isolate's error listener.
  isolate('Isolate error'),

  /// Android's uncaught exception handler (Kotlin/Java), read at next start.
  native('Android crash'),

  /// Caught by the app and recorded on purpose (backup, scan...).
  caught('Handled error');

  const ErrorSource(this.label);
  final String label;

  static ErrorSource byName(String? name) =>
      ErrorSource.values.firstWhere((s) => s.name == name, orElse: () => ErrorSource.caught);
}

/// One recorded error. Identical errors in a row are folded into one entry
/// with a [count].
@immutable
class ErrorLogEntry {
  const ErrorLogEntry({
    required this.time,
    required this.source,
    required this.type,
    required this.message,
    required this.stack,
    this.context,
    this.version = '',
    this.count = 1,
  });

  /// When it last happened.
  final DateTime time;
  final ErrorSource source;

  /// The error's class, e.g. "StateError".
  final String type;

  /// Sanitized and shortened (see [ErrorLog.sanitizeMessage]).
  final String message;

  /// Code locations only, shortened.
  final String stack;

  /// What the app was doing ("backup", "while performing layout"...).
  final String? context;

  /// App version that recorded it.
  final String version;
  final int count;

  String get firstLine {
    final line = message.split('\n').firstWhere((l) => l.trim().isNotEmpty, orElse: () => '');
    return line.trim();
  }

  /// Same error at the same place: folded into one entry.
  bool sameAs(ErrorLogEntry o) =>
      o.source == source &&
      o.type == type &&
      o.message == message &&
      o.context == context &&
      o.stack.split('\n').first == stack.split('\n').first;

  ErrorLogEntry again(DateTime at) => ErrorLogEntry(
    time: at,
    source: source,
    type: type,
    message: message,
    stack: stack,
    context: context,
    version: version,
    count: count + 1,
  );

  Map<String, Object?> toJson() => {
    't': time.millisecondsSinceEpoch,
    'src': source.name,
    'type': type,
    'msg': message,
    'stack': stack,
    if (context != null) 'ctx': context,
    'v': version,
    if (count != 1) 'n': count,
  };

  static ErrorLogEntry? fromJson(Object? json) {
    if (json is! Map) return null;
    final t = json['t'];
    if (t is! int) return null;
    return ErrorLogEntry(
      time: DateTime.fromMillisecondsSinceEpoch(t),
      source: ErrorSource.byName(json['src'] as String?),
      type: (json['type'] as String?) ?? 'Error',
      message: (json['msg'] as String?) ?? '',
      stack: (json['stack'] as String?) ?? '',
      context: json['ctx'] as String?,
      version: (json['v'] as String?) ?? '',
      count: (json['n'] as int?) ?? 1,
    );
  }
}

class ErrorLog {
  ErrorLog._();

  /// The log, in the app support folder (Android: files/).
  static const fileName = 'error_log.json';

  /// Android crashes, appended by CrashLog.kt while the app dies; folded into
  /// the log (and cleaned) at the next start.
  static const nativeFileName = 'error_log_native.jsonl';

  static const maxEntries = 100;
  static const maxBytes = 256 * 1024;
  static const maxMessageChars = 300;
  static const maxStackLines = 40;
  static const maxStackChars = 6000;

  static const _channel = MethodChannel('com.h4636oh.vauleto/error_log');

  /// What the log keeps and what it removes, shown on the Error log page.
  static const privacyRules = <String>[
    'Only the time, app version, where the error happened, its type, a short message and the code locations (stack trace) are kept. Shared logs add the Android version and phone model.',
    'Messages are cut to $maxMessageChars characters.',
    'Text in quotes is removed, since it can be what the app was reading.',
    'Runs of 4 or more digits (card, ID and phone numbers, dates) become ••••.',
    'Email addresses, file paths and content:// addresses are replaced.',
    'Long encoded data (base64, hex keys) is replaced.',
    'The log is stored on this phone only, unencrypted so it can record errors before unlock, and is never part of a backup. Nothing is sent unless you share it.',
  ];

  // ---------------------------------------------------------------- sanitize

  static final _dataUri = RegExp(r'\bdata:[\w/+.-]*;?[^\s]*');
  static final _uri = RegExp(r'''(?:file|content)://[^\s'",)\]}>]*''');
  static final _path = RegExp(
    r'''(?:^|(?<=[\s(\[{<:=,'"]))(?:~|/(?:data|storage|sdcard|mnt|tmp|var|private|Users|home|system|proc|dev|cache|apex|vendor|product|odm|root|run|opt|etc|usr))(?:/[^\s'",)\]}>]*)?''',
    multiLine: true,
  );
  static final _email = RegExp(r'[\w.+-]+@[\w-]+(?:\.[\w-]+)+');
  static final _doubleQuoted = RegExp(r'"[^"\n]*(?:"|$)', multiLine: true);
  static final _curlyQuoted = RegExp('[“‘][^”’\\n]*(?:[”’]|\$)', multiLine: true);
  static final _singleQuoted = RegExp(r"(?<![\w])'[^'\n]*(?:'|$)", multiLine: true);
  static final _blob = RegExp(r'[A-Za-z0-9+/_-]{20,}={0,2}');
  static final _hex = RegExp(r'\b(?:0x)?[0-9a-fA-F]{16,}\b');
  static final _digits = RegExp(r'\d(?:[ .,:/-]?\d){3,}');

  static bool _looksEncoded(String s) {
    final upper = s.contains(RegExp('[A-Z]'));
    final lower = s.contains(RegExp('[a-z]'));
    final digitOrSymbol = s.contains(RegExp(r'[0-9+=]'));
    return upper && lower && digitOrSymbol;
  }

  /// An error message made safe to keep: quoted text, long numbers, emails,
  /// paths and encoded data removed, then cut to [maxMessageChars].
  static String sanitizeMessage(String raw) {
    // Bound the regex work; anything past this is cut anyway.
    var s = raw.length > 4000 ? raw.substring(0, 4000) : raw;
    s = s.replaceAll(_dataUri, '[data]');
    s = s.replaceAll(_uri, '[path]');
    s = s.replaceAll(_doubleQuoted, '"…"');
    s = s.replaceAll(_curlyQuoted, '“…”');
    s = s.replaceAll(_singleQuoted, "'…'");
    s = s.replaceAll(_path, '[path]');
    s = s.replaceAll(_email, '[email]');
    s = s.replaceAllMapped(_blob, (m) => _looksEncoded(m[0]!) ? '[data]' : m[0]!);
    s = s.replaceAllMapped(
      _hex,
      (m) => m[0]!.contains(RegExp(r'\d')) && m[0]!.contains(RegExp('[a-fA-F]')) ? '[data]' : m[0]!,
    );
    s = s.replaceAll(_digits, '••••');
    s = s.trim();
    if (s.length > maxMessageChars) s = '${s.substring(0, maxMessageChars - 1)}…';
    return s;
  }

  /// A stack trace: code locations only, but paths and emails are removed
  /// all the same (line numbers stay), and it is shortened.
  static String sanitizeStack(String raw) {
    final lines = raw.split('\n').where((l) => l.trim().isNotEmpty).toList();
    final kept = lines.take(maxStackLines).map((l) {
      var s = l.length > 400 ? l.substring(0, 400) : l;
      s = s.replaceAll(_uri, '[path]');
      s = s.replaceAll(_path, '[path]');
      s = s.replaceAll(_email, '[email]');
      s = s.replaceAll(_doubleQuoted, '"…"');
      s = s.replaceAllMapped(_blob, (m) => _looksEncoded(m[0]!) && !m[0]!.contains('/') ? '[data]' : m[0]!);
      return s.trimRight();
    }).toList();
    if (lines.length > maxStackLines) kept.add('… ${lines.length - maxStackLines} more lines');
    var out = kept.join('\n');
    if (out.length > maxStackChars) out = '${out.substring(0, maxStackChars)}\n…';
    return out;
  }

  /// The raw text of an error, before [sanitizeMessage]. Leaves out the
  /// parts known to quote data (a FormatException's source, a
  /// PlatformException's details, a FlutterError's diagnostics past its
  /// summary).
  static String describe(Object error) {
    if (error is FormatException) {
      final at = error.offset == null ? '' : ' (at offset ${error.offset})';
      return '${error.message}$at';
    }
    if (error is PlatformException) {
      return '${error.code}${error.message == null ? '' : ': ${error.message}'}';
    }
    if (error is FlutterError) return error.diagnostics.isEmpty ? '' : error.diagnostics.first.toString();
    if (error is MissingPluginException) return error.message ?? '';
    final text = error.toString();
    // "StateError: Bad state: x" → "Bad state: x"; the type is kept apart.
    final type = error.runtimeType.toString();
    return text.startsWith('$type: ') ? text.substring(type.length + 2) : text;
  }

  // ---------------------------------------------------------------- storage

  static List<ErrorLogEntry>? _entries;
  static Future<void> _queue = Future<void>.value();
  static String? _version;

  /// Told after every change (record, clear), for the Error log page.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// Tests: the folder for the log (default: app support folder).
  @visibleForTesting
  static Future<Directory> Function()? debugDirectory;

  /// Tests: Android version and phone model for the share header.
  @visibleForTesting
  static ({String android, String model})? debugDeviceInfo;

  /// Tests: replaces the system share sheet.
  @visibleForTesting
  static Future<void> Function(XFile file, String subject)? debugShare;

  /// Tests: where the shared .txt is written (default: the share folder).
  @visibleForTesting
  static Future<Directory> Function()? debugShareDirectory;

  /// Tests: the clock.
  @visibleForTesting
  static DateTime Function()? debugNow;

  /// Tests: forgets everything in memory (not the file) and the overrides.
  @visibleForTesting
  static void debugReset() {
    _entries = null;
    _queue = Future<void>.value();
    _version = null;
    debugDirectory = null;
    debugDeviceInfo = null;
    debugShare = null;
    debugShareDirectory = null;
    debugNow = null;
  }

  static DateTime _now() => (debugNow ?? DateTime.now)();

  static Future<Directory> _dir() => (debugDirectory ?? getApplicationSupportDirectory)();

  static Future<File> _file() async => File('${(await _dir()).path}/$fileName');

  /// Runs [op] after everything queued before it; errors inside the log
  /// never reach the error hooks (that would loop).
  static Future<T?> _run<T>(Future<T> Function() op) {
    final done = Completer<T?>();
    _queue = _queue.then((_) async {
      try {
        done.complete(await op());
      } catch (e) {
        if (kDebugMode) debugPrint('ErrorLog: $e');
        done.complete(null);
      }
    });
    return done.future;
  }

  static Future<String> _appVersion() async {
    final cached = _version;
    if (cached != null) return cached;
    try {
      final info = await PackageInfo.fromPlatform();
      return _version = info.buildNumber.isEmpty ? info.version : '${info.version} (${info.buildNumber})';
    } catch (_) {
      return _version = '';
    }
  }

  /// Loaded once, with any Android crashes since the last start folded in.
  static Future<List<ErrorLogEntry>> _load() async {
    final cached = _entries;
    if (cached != null) return cached;
    final list = <ErrorLogEntry>[];
    try {
      final file = await _file();
      if (await file.exists()) {
        final json = jsonDecode(await file.readAsString());
        if (json is List) {
          for (final e in json) {
            final entry = ErrorLogEntry.fromJson(e);
            if (entry != null) list.add(entry);
          }
        }
      }
    } catch (_) {
      // Unreadable: start again.
    }
    _entries = list;
    if (await _importNative(list)) await _save(list);
    return list;
  }

  static Future<bool> _importNative(List<ErrorLogEntry> list) async {
    final File file;
    try {
      file = File('${(await _dir()).path}/$nativeFileName');
      if (!await file.exists()) return false;
    } catch (_) {
      return false;
    }
    final version = await _appVersion();
    try {
      for (final line in await file.readAsLines()) {
        if (line.trim().isEmpty) continue;
        try {
          final json = jsonDecode(line);
          if (json is! Map) continue;
          _add(
            list,
            ErrorLogEntry(
              time: DateTime.fromMillisecondsSinceEpoch((json['time'] as num?)?.toInt() ?? 0),
              source: ErrorSource.native,
              type: _shortType((json['type'] as String?) ?? 'Throwable'),
              message: sanitizeMessage((json['message'] as String?) ?? ''),
              stack: sanitizeStack((json['stack'] as String?) ?? ''),
              version: (json['version'] as String?) ?? version,
            ),
          );
        } catch (_) {}
      }
    } finally {
      // Raw (uncleaned) messages: never keep them past this point.
      try {
        await file.delete();
      } catch (_) {}
    }
    return true;
  }

  static String _shortType(String type) {
    final cleaned = type.replaceAll(RegExp(r'[^\w.$<>, ]'), '');
    return cleaned.length > 80 ? cleaned.substring(0, 80) : cleaned;
  }

  static void _add(List<ErrorLogEntry> list, ErrorLogEntry entry) {
    if (list.isNotEmpty && list.last.sameAs(entry)) {
      list[list.length - 1] = list.last.again(entry.time);
    } else {
      list.add(entry);
    }
    while (list.length > maxEntries) {
      list.removeAt(0);
    }
  }

  /// The JSON of [list], dropping the oldest entries until it fits
  /// [maxBytes].
  static String _encode(List<ErrorLogEntry> list) {
    var text = jsonEncode([for (final e in list) e.toJson()]);
    while (utf8.encode(text).length > maxBytes && list.isNotEmpty) {
      final drop = (list.length / 10).ceil();
      list.removeRange(0, drop);
      text = jsonEncode([for (final e in list) e.toJson()]);
    }
    return text;
  }

  static Future<void> _save(List<ErrorLogEntry> list) async {
    final file = await _file();
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(_encode(list), flush: true);
    await tmp.rename(file.path);
    revision.value++;
  }

  // ---------------------------------------------------------------- record

  /// Records [error]. Safe to call from anywhere, any time; never throws.
  /// [context] says what the app was doing (kept after [sanitizeMessage]).
  static Future<void> record(
    Object error,
    StackTrace? stack, {
    ErrorSource source = ErrorSource.caught,
    String? context,
  }) {
    final at = _now();
    String type;
    String message;
    String trace;
    try {
      type = _shortType(error.runtimeType.toString());
      message = sanitizeMessage(describe(error));
      trace = sanitizeStack(stack?.toString() ?? '');
    } catch (_) {
      type = 'Error';
      message = '';
      trace = '';
    }
    final ctx = context == null ? null : sanitizeMessage(context);
    return _run(() async {
      final list = await _load();
      _add(
        list,
        ErrorLogEntry(
          time: at,
          source: source,
          type: type,
          message: message,
          stack: trace,
          context: (ctx?.isEmpty ?? true) ? null : ctx,
          version: await _appVersion(),
        ),
      );
      await _save(list);
    });
  }

  /// FlutterError.onError's details.
  static Future<void> recordFlutterError(FlutterErrorDetails details) {
    String? ctx;
    try {
      ctx = details.context?.toDescription();
    } catch (_) {}
    final where = [?ctx, if (details.library != null) details.library!].join(' · ');
    return record(
      details.exception,
      details.stack,
      source: ErrorSource.flutter,
      context: where.isEmpty ? null : where,
    );
  }

  static bool _installed = false;

  /// Hooks the framework's and the platform's error handlers (call once,
  /// after the binding is initialized) and folds in any Android crash
  /// recorded since the last start.
  static void install({bool isolateListener = true}) {
    if (_installed) return;
    _installed = true;
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      recordFlutterError(details);
      previous?.call(details);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      record(error, stack, source: ErrorSource.async);
      if (kDebugMode) debugPrint('Uncaught: $error\n$stack');
      // Handled: in release builds nothing goes to the system log.
      return true;
    };
    if (isolateListener) {
      final port = RawReceivePort((Object? pair) {
        if (pair is! List || pair.isEmpty) return;
        final stack = pair.length > 1 && pair[1] is String ? StackTrace.fromString(pair[1] as String) : null;
        record(IsolateError('${pair[0]}'), stack, source: ErrorSource.isolate);
      });
      Isolate.current.addErrorListener(port.sendPort);
    }
    _run(_load);
  }

  @visibleForTesting
  static void debugUninstall() => _installed = false;

  // ---------------------------------------------------------------- read

  /// Newest first.
  static Future<List<ErrorLogEntry>> entries() async {
    final list = await _run(_load);
    return List.unmodifiable((list ?? const <ErrorLogEntry>[]).reversed);
  }

  /// The Settings row's subtitle: "No errors", "3 errors · last today".
  static Future<String> summary() async {
    final list = await entries();
    return summaryOf(list, _now());
  }

  static String summaryOf(List<ErrorLogEntry> newestFirst, DateTime now) {
    if (newestFirst.isEmpty) return 'No errors';
    final n = newestFirst.fold<int>(0, (a, e) => a + e.count);
    final last = newestFirst.first.time;
    final days = DateTime(now.year, now.month, now.day).difference(DateTime(last.year, last.month, last.day)).inDays;
    final when = days <= 0
        ? 'today'
        : days == 1
        ? 'yesterday'
        : '$days days ago';
    return '$n error${n == 1 ? '' : 's'} · last $when';
  }

  static Future<void> clear() async {
    await _run(() async {
      _entries = [];
      final file = await _file();
      if (await file.exists()) await file.delete();
      revision.value++;
    });
  }

  static Future<({String android, String model})> _deviceInfo() async {
    final override = debugDeviceInfo;
    if (override != null) return override;
    try {
      final info = await _channel.invokeMapMethod<String, Object?>('deviceInfo');
      if (info != null) {
        final make = '${info['manufacturer'] ?? ''}'.trim();
        final model = '${info['model'] ?? ''}'.trim();
        return (
          android: '${info['release'] ?? '?'} (API ${info['sdk'] ?? '?'})',
          model: model.toLowerCase().startsWith(make.toLowerCase()) || make.isEmpty ? model : '$make $model',
        );
      }
    } catch (_) {}
    return (android: 'unknown', model: 'unknown');
  }

  static String _stamp(DateTime t) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }

  /// The shared text: a header (app version, Android version, phone model),
  /// then every entry, newest first.
  static Future<String> exportText() async {
    final list = await entries();
    final device = await _deviceInfo();
    final b = StringBuffer()
      ..writeln('Vauleto error log')
      ..writeln('App version: ${await _appVersion()}')
      ..writeln('Android: ${device.android}')
      ..writeln('Device: ${device.model}')
      ..writeln('Exported: ${_stamp(_now())}')
      ..writeln('Entries: ${list.length}')
      ..writeln()
      ..writeln('No document contents are included. Messages are shortened, and quoted text, '
          'long numbers, emails, file paths and encoded data are removed before anything is saved.');
    for (var i = 0; i < list.length; i++) {
      final e = list[i];
      b
        ..writeln()
        ..writeln('--- ${i + 1}. ${_stamp(e.time)} · ${e.source.label} · ${e.type}${e.count > 1 ? ' (×${e.count})' : ''}')
        ..writeln('Version: ${e.version.isEmpty ? '?' : e.version}');
      if (e.context != null) b.writeln('Context: ${e.context}');
      b.writeln('Message: ${e.message.isEmpty ? '(none)' : e.message}');
      if (e.stack.isNotEmpty) {
        b.writeln('Stack:');
        for (final line in e.stack.split('\n')) {
          b.writeln('  $line');
        }
      }
    }
    return b.toString();
  }

  /// Shares the log as a .txt file through the system share sheet. False if
  /// it could not be shared.
  static Future<bool> share() async {
    final text = await exportText();
    return AppLifecycleManager.runWithShareSheet(() async {
      File? file;
      try {
        final dir = await (debugShareDirectory ?? TempFiles.shareDirectory)();
        final d = _now();
        final name = 'vauleto-error-log-${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}.txt';
        file = File('${dir.path}/$name');
        await file.writeAsString(text, flush: true);
        final x = XFile(file.path, mimeType: 'text/plain', name: name);
        const subject = 'Vauleto error log';
        final share = debugShare;
        if (share != null) {
          await share(x, subject);
        } else {
          await Share.shareXFiles([x], subject: subject);
        }
        return true;
      } catch (e) {
        if (kDebugMode) debugPrint('Error sharing log: $e');
        return false;
      } finally {
        try {
          if (file != null && await file.exists()) await file.delete();
        } catch (_) {}
      }
    });
  }
}

/// An uncaught error reported by the isolate's error listener (as text).
class IsolateError {
  IsolateError(this.text);
  final String text;
  @override
  String toString() => text;
}
