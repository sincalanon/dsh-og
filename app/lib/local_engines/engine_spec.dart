// The local inference engines DSH Go can run on this computer and hand to the
// chat as a channel: what each one is called, where it listens and how it starts.
//
// All three speak the OpenAI API, so a running engine becomes an ordinary
// custom channel (ProviderActions.save); nothing in the engine core changes.

import 'dart:io';

enum LocalEngineId { llamaCpp, magnitude, strata }

class LocalEngineSpec {
  const LocalEngineSpec({
    required this.id,
    required this.label,
    required this.repo,
    required this.license,
    required this.executables,
    required this.defaultPort,
    required this.basePath,
    required this.portEditable,
    required this.needsModelFile,
    required this.note,
  });

  final LocalEngineId id;
  final String label;

  /// GitHub `owner/name`: releases, the official page.
  final String repo;
  final String license;

  /// File names looked for on PATH, Windows first.
  final List<String> executables;
  final int defaultPort;

  /// The OpenAI-compatible prefix (`/v1`).
  final String basePath;

  /// False when the engine picks its own port and we only read it.
  final bool portEditable;

  /// llama.cpp serves one GGUF file given at start.
  final bool needsModelFile;

  /// One line under the engine's name.
  final String note;

  String get key => id.name;
  String get repoUrl => 'https://github.com/$repo';
  String get releasesUrl => 'https://github.com/$repo/releases';
  Uri get latestReleaseApi => Uri.parse('https://api.github.com/repos/$repo/releases/latest');

  /// The channel's route name on the engine (stable, so a restart updates it).
  String get channelName => '本地 · $label';

  String baseUrl(int port) => 'http://127.0.0.1:$port$basePath';

  /// Arguments that start the server.
  List<String> startArgs({required int port, String? modelFile, String extra = ''}) {
    final more = extra.trim().isEmpty ? const <String>[] : _splitArgs(extra);
    return switch (id) {
      LocalEngineId.llamaCpp => [
        if (modelFile != null && modelFile.isNotEmpty) ...['-m', modelFile],
        '--host',
        '127.0.0.1',
        '--port',
        '$port',
        ...more,
      ],
      LocalEngineId.magnitude => ['serve', ...more],
      // `--no-tui` leaves the server running in the background; launch returns.
      LocalEngineId.strata => ['launch', '--yes', '--no-tui', ...more],
    };
  }

  /// Strata stops through its own command; the others by ending the process.
  List<String>? get stopArgs => id == LocalEngineId.strata ? const ['launch', '--stop'] : null;

  /// Whether the start command returns while the server keeps running.
  bool get detaches => id == LocalEngineId.strata;

  List<String> get versionArgs => const ['--version'];
}

const localEngines = <LocalEngineSpec>[
  LocalEngineSpec(
    id: LocalEngineId.llamaCpp,
    label: 'llama.cpp',
    repo: 'ggml-org/llama.cpp',
    license: 'MIT',
    executables: ['llama-server.exe', 'llama-server'],
    defaultPort: 8080,
    basePath: '/v1',
    portEditable: true,
    needsModelFile: true,
    note: 'llama-server，运行一个 GGUF 模型文件',
  ),
  LocalEngineSpec(
    id: LocalEngineId.magnitude,
    label: 'Magnitude',
    repo: 'magnitudedev/magnitude',
    license: 'Apache-2.0',
    executables: ['magnitude.exe', 'magnitude.cmd', 'magnitude'],
    defaultPort: 10100,
    basePath: '/inference/v1',
    portEditable: false,
    needsModelFile: false,
    note: 'magnitude serve，模型在 Magnitude 里选择',
  ),
  LocalEngineSpec(
    id: LocalEngineId.strata,
    label: 'Strata',
    repo: 'Niko1221/Strata',
    license: 'MIT',
    executables: ['strata.exe', 'strata.cmd', 'strata'],
    defaultPort: 8080,
    basePath: '/v1',
    portEditable: false,
    needsModelFile: false,
    note: 'strata launch，仅支持 NVIDIA / AMD 显卡',
  ),
];

LocalEngineSpec localEngine(LocalEngineId id) => localEngines.firstWhere((e) => e.id == id);

/// Splits `--ctx-size 8192 -ngl 99 "a b"` into arguments.
List<String> _splitArgs(String text) {
  final out = <String>[];
  final pattern = RegExp(r'"([^"]*)"|(\S+)');
  for (final m in pattern.allMatches(text)) {
    out.add(m.group(1) ?? m.group(2)!);
  }
  return out;
}

/// Whether a path names a Windows batch file, which needs a shell to run.
bool needsShell(String path) {
  final lower = path.toLowerCase();
  return Platform.isWindows && (lower.endsWith('.cmd') || lower.endsWith('.bat'));
}
