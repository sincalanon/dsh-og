// One-click install and update of the local engines on Windows.
//
// llama.cpp: the release zip for this computer (CUDA, Vulkan or CPU) into
// %LOCALAPPDATA%\dsh-og\engines\llama.cpp\<tag>, older builds removed after.
// Magnitude and Strata: their own official PowerShell installers, which also
// update an existing install in place.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'engine_spec.dart';
import 'hardware_probe.dart';

/// Which llama.cpp build to fetch.
enum LlamaVariant { cuda, vulkan, cpu }

extension LlamaVariantLabel on LlamaVariant {
  String get label => switch (this) {
    LlamaVariant.cuda => 'CUDA（NVIDIA，最快，约 780 MB）',
    LlamaVariant.vulkan => 'Vulkan（任意独立 / 集成显卡，约 30 MB）',
    LlamaVariant.cpu => 'CPU（无显卡，约 28 MB）',
  };

  /// The release asset's middle part (`llama-<tag>-bin-<part>.zip`).
  String get asset => switch (this) {
    LlamaVariant.cuda => 'win-cuda-12.4-x64',
    LlamaVariant.vulkan => 'win-vulkan-x64',
    LlamaVariant.cpu => 'win-cpu-x64',
  };
}

/// Vulkan for a real graphics card (it runs on NVIDIA, AMD and Intel alike),
/// CPU otherwise. CUDA is offered, not chosen: its runtime is ~400 MB more.
LlamaVariant suggestedLlamaVariant(HardwareInfo? hw) {
  if (hw == null) return LlamaVariant.cpu;
  if (hw.hasDedicatedGpu) return LlamaVariant.vulkan;
  final anyGpu = hw.gpus.any((g) {
    final n = g.name.toLowerCase();
    return n.contains('intel') && (n.contains('arc') || n.contains('iris'));
  });
  return anyGpu ? LlamaVariant.vulkan : LlamaVariant.cpu;
}

/// Where dsh-og keeps the engines it installs.
Directory enginesHome() {
  final base = Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path;
  return Directory('$base${Platform.pathSeparator}dsh-og${Platform.pathSeparator}engines');
}

/// Places the official installers put the engines, for when PATH is stale.
List<String> knownLocations(LocalEngineSpec spec) {
  final local = Platform.environment['LOCALAPPDATA'];
  if (!Platform.isWindows || local == null) return const [];
  return switch (spec.id) {
    LocalEngineId.magnitude => ['$local\\Programs\\Magnitude CLI\\magnitude.exe'],
    LocalEngineId.strata => ['$local\\Strata\\terminal\\current\\bin\\strata.cmd'],
    LocalEngineId.llamaCpp => [for (final dir in _llamaBuilds()) '${dir.path}\\llama-server.exe'],
  };
}

/// Installed llama.cpp builds, newest first (`b13815` > `b13790`).
List<Directory> _llamaBuilds() {
  final root = Directory('${enginesHome().path}${Platform.pathSeparator}llama.cpp');
  if (!root.existsSync()) return const [];
  final dirs = root.listSync().whereType<Directory>().toList();
  int n(Directory d) =>
      int.tryParse(RegExp(r'\d+').firstMatch(d.uri.pathSegments.where((s) => s.isNotEmpty).last)?.group(0) ?? '') ?? 0;
  dirs.sort((a, b) => n(b).compareTo(n(a)));
  return dirs;
}

/// What an install is doing, for the page.
class InstallProgress {
  const InstallProgress(this.step, {this.fraction});
  final String step;

  /// 0..1 while downloading; null when unknown.
  final double? fraction;
}

typedef ProgressSink = void Function(InstallProgress progress);

class InstallFailure implements Exception {
  InstallFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The newest llama.cpp build tag (`b13815`): `releases/latest` points at a
/// source-only tag, so the list is read instead.
Future<String> latestLlamaTag() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final req = await client.getUrl(Uri.parse('https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=10'));
    req.headers
      ..set(HttpHeaders.acceptHeader, 'application/vnd.github+json')
      ..set(HttpHeaders.userAgentHeader, 'dsh-og');
    final res = await req.close().timeout(const Duration(seconds: 15));
    final body = await res.transform(utf8.decoder).join();
    if (res.statusCode != 200) throw InstallFailure('GitHub 返回 ${res.statusCode}');
    for (final r in jsonDecode(body) as List) {
      final tag = (r as Map)['tag_name'] as String? ?? '';
      final assets = (r['assets'] as List?) ?? const [];
      if (RegExp(r'^b\d+$').hasMatch(tag) && assets.isNotEmpty && r['prerelease'] != true) return tag;
    }
    throw InstallFailure('没找到可用的 llama.cpp 发布版本');
  } on InstallFailure {
    rethrow;
  } catch (error) {
    throw InstallFailure('连不上 GitHub：$error');
  } finally {
    client.close(force: true);
  }
}

/// GitHub first, then the public accelerators the app's updater also uses.
List<Uri> _downloadRoutes(String url) => [
  Uri.parse(url),
  Uri.parse('https://ghfast.top/$url'),
  Uri.parse('https://gh-proxy.com/$url'),
];

Future<void> _download(String url, File to, String label, ProgressSink progress) async {
  Object? last;
  for (final route in _downloadRoutes(url)) {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(route);
      req.headers.set(HttpHeaders.userAgentHeader, 'dsh-og');
      final res = await req.close();
      if (res.statusCode != 200) throw InstallFailure('${route.host} 返回 ${res.statusCode}');
      final total = res.contentLength;
      var got = 0;
      final sink = to.openWrite();
      var lastShown = DateTime.fromMillisecondsSinceEpoch(0);
      try {
        await for (final chunk in res.timeout(const Duration(seconds: 60))) {
          sink.add(chunk);
          got += chunk.length;
          final now = DateTime.now();
          if (now.difference(lastShown) > const Duration(milliseconds: 300)) {
            lastShown = now;
            progress(
              InstallProgress(
                '下载 $label（${route.host}）${formatMb(got)}${total > 0 ? ' / ${formatMb(total)}' : ''}',
                fraction: total > 0 ? got / total : null,
              ),
            );
          }
        }
      } finally {
        await sink.close();
      }
      if (total > 0 && got != total) throw InstallFailure('下载不完整');
      return;
    } catch (error) {
      last = error;
      if (to.existsSync()) to.deleteSync();
    } finally {
      client.close(force: true);
    }
  }
  throw InstallFailure('下载失败：$last');
}

String formatMb(int bytes) => '${(bytes / (1024 * 1024)).toStringAsFixed(bytes > 100 * 1024 * 1024 ? 0 : 1)} MB';

/// Unpacks with Windows' own tar.exe (it reads zip).
Future<void> _unzip(File zip, Directory into) async {
  into.createSync(recursive: true);
  final tar = '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\System32\\tar.exe';
  final r = await Process.run(tar, ['-xf', zip.path, '-C', into.path]);
  if (r.exitCode != 0) throw InstallFailure('解压失败：${r.stderr}');
}

/// Installs (or updates to) the newest llama.cpp build; returns llama-server.exe.
Future<String> installLlamaCpp(LlamaVariant variant, ProgressSink progress) async {
  if (!Platform.isWindows) throw InstallFailure('一键安装目前只支持 Windows');
  progress(const InstallProgress('查询最新版本…'));
  final tag = await latestLlamaTag();
  final root = Directory('${enginesHome().path}\\llama.cpp');
  final target = Directory('${root.path}\\$tag');
  final exe = '${target.path}\\llama-server.exe';
  if (File(exe).existsSync()) return exe;
  final scratch = await Directory.systemTemp.createTemp('dsh-og-llama-');
  try {
    final base = 'https://github.com/ggml-org/llama.cpp/releases/download/$tag';
    final main = File('${scratch.path}\\llama.zip');
    await _download('$base/llama-$tag-bin-${variant.asset}.zip', main, 'llama.cpp $tag', progress);
    final staging = Directory('${scratch.path}\\out');
    progress(const InstallProgress('解压…'));
    await _unzip(main, staging);
    if (variant == LlamaVariant.cuda) {
      final rt = File('${scratch.path}\\cudart.zip');
      await _download('$base/cudart-llama-bin-${variant.asset}.zip', rt, 'CUDA 运行库', progress);
      await _unzip(rt, staging);
    }
    // Some builds wrap everything in one folder.
    var source = staging;
    if (!File('${staging.path}\\llama-server.exe').existsSync()) {
      final inner = staging.listSync().whereType<Directory>().where(
        (d) => File('${d.path}\\llama-server.exe').existsSync(),
      );
      if (inner.isEmpty) throw InstallFailure('压缩包里没有 llama-server.exe');
      source = inner.first;
    }
    root.createSync(recursive: true);
    if (target.existsSync()) target.deleteSync(recursive: true);
    await source.rename(target.path);
    // Keep only this build.
    for (final old in _llamaBuilds()) {
      if (old.path != target.path) {
        try {
          old.deleteSync(recursive: true);
        } catch (_) {}
      }
    }
    return exe;
  } finally {
    try {
      scratch.deleteSync(recursive: true);
    } catch (_) {}
  }
}

/// The official one-line installer of Magnitude or Strata, run in PowerShell.
String? officialInstallerScript(LocalEngineSpec spec) => switch (spec.id) {
  LocalEngineId.magnitude => 'irm https://magnitude.dev/install.ps1 | iex',
  LocalEngineId.strata =>
    'irm -TimeoutSec 120 https://github.com/Niko1221/Strata/releases/latest/download/install.ps1 | iex',
  LocalEngineId.llamaCpp => null,
};

/// Runs the official installer, streaming its output; returns the executable.
Future<String?> runOfficialInstaller(
  LocalEngineSpec spec,
  ProgressSink progress,
  void Function(String line) log,
) async {
  if (!Platform.isWindows) throw InstallFailure('一键安装目前只支持 Windows');
  final script = officialInstallerScript(spec);
  if (script == null) throw InstallFailure('${spec.label} 没有官方安装脚本');
  progress(InstallProgress('运行 ${spec.label} 官方安装程序…'));
  final process = await Process.start(
    'powershell.exe',
    [
      '-NoProfile',
      '-NonInteractive',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      r"[Console]::OutputEncoding = [Text.Encoding]::UTF8; $ProgressPreference = 'SilentlyContinue'; " + script,
    ],
    environment: const {'NO_COLOR': '1'},
  );
  void take(String chunk) {
    for (final line in chunk.split(RegExp(r'\r?\n'))) {
      final clean = line.replaceAll(RegExp(r'\x1B\[[0-9;?]*[A-Za-z]'), '').trimRight();
      if (clean.trim().isNotEmpty) {
        log(clean);
        progress(InstallProgress(clean.length > 80 ? '${clean.substring(0, 80)}…' : clean));
      }
    }
  }

  process.stdout.transform(const Utf8Decoder(allowMalformed: true)).listen(take);
  process.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen(take);
  final code = await process.exitCode.timeout(
    const Duration(minutes: 20),
    onTimeout: () {
      process.kill();
      return -1;
    },
  );
  if (code != 0) throw InstallFailure('${spec.label} 安装程序退出（代码 $code），见下方日志');
  for (final path in knownLocations(spec)) {
    if (File(path).existsSync()) return path;
  }
  return null;
}
