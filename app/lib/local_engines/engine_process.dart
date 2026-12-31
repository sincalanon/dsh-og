// Finding, starting, stopping and asking a local engine: PATH lookup, its
// version, whether its port answers, its model list and the latest release.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'engine_installer.dart' show knownLocations, latestLlamaTag;
import 'engine_spec.dart';

/// Where [spec] is: a build dsh-og installed, then PATH, then where the
/// official installers put it (PATH in this process predates an install).
Future<String?> findEngine(LocalEngineSpec spec) async {
  final known = knownLocations(spec);
  if (spec.id == LocalEngineId.llamaCpp) {
    for (final path in known) {
      if (File(path).existsSync()) return path;
    }
  }
  if (await findOnPath(spec) case final onPath?) return onPath;
  for (final path in known) {
    if (File(path).existsSync()) return path;
  }
  return null;
}

/// The first of [spec]'s executables on PATH; null when none is.
Future<String?> findOnPath(LocalEngineSpec spec) async {
  for (final name in spec.executables) {
    try {
      final r = Platform.isWindows
          ? await Process.run('where.exe', [name]).timeout(const Duration(seconds: 5))
          : await Process.run('which', [name]).timeout(const Duration(seconds: 5));
      if (r.exitCode != 0) continue;
      final first = (r.stdout as String)
          .split(RegExp(r'\r?\n'))
          .map((l) => l.trim())
          .firstWhere((l) => l.isNotEmpty, orElse: () => '');
      if (first.isNotEmpty && File(first).existsSync()) return first;
    } catch (_) {}
  }
  return null;
}

/// `--version`'s first meaningful line, e.g. `version: 5678 (abc123)`.
Future<String?> engineVersion(LocalEngineSpec spec, String path) async {
  try {
    final r = await Process.run(
      path,
      spec.versionArgs,
      runInShell: needsShell(path),
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    ).timeout(const Duration(seconds: 15));
    final text = '${r.stdout}\n${r.stderr}';
    for (final line in text.split(RegExp(r'\r?\n'))) {
      final t = line.trim();
      if (t.isEmpty) continue;
      final m = RegExp(r'(?:version[:\s]+)?v?(\d+(?:\.\d+)*(?:[-+][\w.]+)?)', caseSensitive: false).firstMatch(t);
      if (m != null && (t.toLowerCase().contains('version') || RegExp(r'^v?\d').hasMatch(t))) return m.group(1);
    }
  } catch (_) {}
  return null;
}

/// Whether something listens on 127.0.0.1:[port].
Future<bool> portInUse(int port) async {
  try {
    final socket = await Socket.connect(InternetAddress.loopbackIPv4, port, timeout: const Duration(milliseconds: 600));
    socket.destroy();
    return true;
  } catch (_) {
    return false;
  }
}

/// The model ids `GET <base>/models` lists; null when nothing OpenAI-like answers.
Future<List<String>?> listModels(String baseUrl, {Duration timeout = const Duration(seconds: 3)}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final req = await client.getUrl(Uri.parse('$baseUrl/models')).timeout(timeout);
    final res = await req.close().timeout(timeout);
    final body = await res.transform(utf8.decoder).join().timeout(timeout);
    if (res.statusCode != 200) return null;
    final json = jsonDecode(body);
    final data = json is Map ? json['data'] ?? json['models'] : null;
    if (data is! List) return null;
    return [
      for (final m in data)
        if (m is Map && (m['id'] ?? m['name'] ?? m['model']) is String) (m['id'] ?? m['name'] ?? m['model']) as String,
    ];
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

class EngineRelease {
  const EngineRelease({required this.tag, required this.url, this.publishedAt});
  final String tag;
  final String url;
  final DateTime? publishedAt;
}

/// The engine's latest GitHub release; null when GitHub can't be reached.
Future<EngineRelease?> latestRelease(LocalEngineSpec spec) async {
  // llama.cpp's `releases/latest` is a source-only tag; its builds are `b<number>`.
  if (spec.id == LocalEngineId.llamaCpp) {
    try {
      final tag = await latestLlamaTag();
      return EngineRelease(tag: tag, url: 'https://github.com/${spec.repo}/releases/tag/$tag');
    } catch (_) {
      return null;
    }
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  try {
    final req = await client.getUrl(spec.latestReleaseApi);
    req.headers
      ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
      ..set(HttpHeaders.userAgentHeader, 'dsh-og');
    final res = await req.close().timeout(const Duration(seconds: 12));
    final body = await res.transform(utf8.decoder).join();
    if (res.statusCode != 200) return null;
    final json = jsonDecode(body) as Map<String, dynamic>;
    final tag = json['tag_name'] as String?;
    if (tag == null) return null;
    return EngineRelease(
      tag: tag,
      url: (json['html_url'] as String?) ?? spec.releasesUrl,
      publishedAt: DateTime.tryParse(json['published_at'] as String? ?? ''),
    );
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// Whether [latestTag] is newer than [installed] (`b5678` vs `5678`, `v0.2.46` vs `0.2.44`).
bool isNewer(String latestTag, String? installed) {
  if (installed == null) return false;
  List<int> nums(String s) => RegExp(r'\d+').allMatches(s).map((m) => int.parse(m.group(0)!)).toList();
  final a = nums(latestTag), b = nums(installed);
  if (a.isEmpty || b.isEmpty) return false;
  for (var i = 0; i < a.length && i < b.length; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return a.length > b.length;
}

/// A running engine this app started: its process and the last lines it printed.
class EngineRun {
  EngineRun._(this.process, this.onExit);

  final Process process;
  final void Function(int code) onExit;
  final log = <String>[];

  static const keepLines = 200;

  static Future<EngineRun> start({
    required String executable,
    required List<String> args,
    required void Function(int code) onExit,
    void Function()? onOutput,
  }) async {
    final process = await Process.start(
      executable,
      args,
      runInShell: needsShell(executable),
      workingDirectory: File(executable).parent.path,
    );
    final run = EngineRun._(process, onExit);
    void take(String chunk) {
      for (final line in chunk.split(RegExp(r'\r?\n'))) {
        if (line.trim().isEmpty) continue;
        run.log.add(line);
      }
      if (run.log.length > keepLines) run.log.removeRange(0, run.log.length - keepLines);
      onOutput?.call();
    }

    process.stdout.transform(const Utf8Decoder(allowMalformed: true)).listen(take);
    process.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen(take);
    unawaited(process.exitCode.then(onExit));
    return run;
  }

  /// Ends the process and its children (`taskkill /T` on Windows).
  Future<void> stop() async {
    if (Platform.isWindows) {
      try {
        await Process.run('taskkill', ['/PID', '${process.pid}', '/T', '/F']).timeout(const Duration(seconds: 10));
        return;
      } catch (_) {}
    }
    process.kill();
  }
}
