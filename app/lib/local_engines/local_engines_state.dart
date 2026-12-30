// What each local engine is doing, its settings (path, port, model file, extra
// arguments, kept on this computer) and the actions on it: detect, start, stop,
// check for updates, and hand the running engine to the chat as a channel.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../state/models_state.dart' show modelCatalogProvider;
import '../state/providers_state.dart';
import 'engine_process.dart';
import 'engine_spec.dart';
import 'hardware_probe.dart';

enum EnginePhase { unknown, missing, stopped, starting, running, stopping, failed }

@immutable
class LocalEngineState {
  const LocalEngineState({
    this.phase = EnginePhase.unknown,
    this.path,
    this.pathFound = false,
    this.port,
    this.modelFile,
    this.extraArgs = '',
    this.version,
    this.latest,
    this.models = const [],
    this.log = const [],
    this.message,
    this.channelId,
    this.registering = false,
    this.startedHere = false,
  });

  final EnginePhase phase;

  /// The executable: chosen by hand, or found on PATH ([pathFound]).
  final String? path;
  final bool pathFound;
  final int? port;
  final String? modelFile;
  final String extraArgs;
  final String? version;
  final EngineRelease? latest;

  /// What `GET /models` listed while running.
  final List<String> models;
  final List<String> log;

  /// The last error or notice, in words.
  final String? message;

  /// The channel this engine was registered as, once it was.
  final String? channelId;
  final bool registering;

  /// Started by this app (so 停止 ends it); false for one already running.
  final bool startedHere;

  bool get running => phase == EnginePhase.running;
  bool get busy => phase == EnginePhase.starting || phase == EnginePhase.stopping || registering;
  bool get updateAvailable => latest != null && isNewer(latest!.tag, version);

  LocalEngineState copyWith({
    EnginePhase? phase,
    String? path,
    bool clearPath = false,
    bool? pathFound,
    int? port,
    String? modelFile,
    bool clearModelFile = false,
    String? extraArgs,
    String? version,
    EngineRelease? latest,
    List<String>? models,
    List<String>? log,
    String? message,
    bool clearMessage = false,
    String? channelId,
    bool? registering,
    bool? startedHere,
  }) => LocalEngineState(
    phase: phase ?? this.phase,
    path: clearPath ? null : (path ?? this.path),
    pathFound: pathFound ?? this.pathFound,
    port: port ?? this.port,
    modelFile: clearModelFile ? null : (modelFile ?? this.modelFile),
    extraArgs: extraArgs ?? this.extraArgs,
    version: version ?? this.version,
    latest: latest ?? this.latest,
    models: models ?? this.models,
    log: log ?? this.log,
    message: clearMessage ? null : (message ?? this.message),
    channelId: channelId ?? this.channelId,
    registering: registering ?? this.registering,
    startedHere: startedHere ?? this.startedHere,
  );
}

class LocalEngineController extends Notifier<LocalEngineState> {
  LocalEngineController(this.id);

  final LocalEngineId id;
  LocalEngineSpec get spec => localEngine(id);

  EngineRun? _run;
  Timer? _poll;
  String _prefix(String key) => 'local_engine.${spec.key}.$key';

  @override
  LocalEngineState build() {
    ref.onDispose(() => _poll?.cancel());
    unawaited(_load());
    return LocalEngineState(port: spec.defaultPort);
  }

  int get port => spec.portEditable ? (state.port ?? spec.defaultPort) : spec.defaultPort;
  String get baseUrl => spec.baseUrl(port);

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final path = prefs.getString(_prefix('path'));
    state = state.copyWith(
      path: path,
      port: prefs.getInt(_prefix('port')) ?? spec.defaultPort,
      modelFile: prefs.getString(_prefix('model')),
      extraArgs: prefs.getString(_prefix('args')) ?? '',
      channelId: prefs.getString(_prefix('channel')),
    );
    await refresh();
  }

  /// Looks for the executable, its version, and whether the port answers.
  Future<void> refresh() async {
    var path = state.path;
    var found = false;
    if (path == null || path.isEmpty) {
      path = await findOnPath(spec);
      found = path != null;
    }
    final models = await listModels(baseUrl);
    final running = models != null;
    final version = path == null ? null : await engineVersion(spec, path);
    if (!ref.mounted) return;
    state = state.copyWith(
      path: path,
      clearPath: path == null,
      pathFound: found,
      version: version,
      models: models ?? const [],
      phase: running
          ? EnginePhase.running
          : state.phase == EnginePhase.starting
          ? EnginePhase.starting
          : (path == null ? EnginePhase.missing : EnginePhase.stopped),
    );
    if (running) _watch();
  }

  Future<void> setPath(String? path) async {
    final prefs = await SharedPreferences.getInstance();
    if (path == null || path.isEmpty) {
      await prefs.remove(_prefix('path'));
      state = state.copyWith(clearPath: true, pathFound: false);
    } else {
      await prefs.setString(_prefix('path'), path);
      state = state.copyWith(path: path, pathFound: false);
    }
    await refresh();
  }

  Future<void> setPort(int port) async {
    if (port < 1 || port > 65535) return;
    await (await SharedPreferences.getInstance()).setInt(_prefix('port'), port);
    state = state.copyWith(port: port);
  }

  Future<void> setModelFile(String? file) async {
    final prefs = await SharedPreferences.getInstance();
    if (file == null || file.isEmpty) {
      await prefs.remove(_prefix('model'));
      state = state.copyWith(clearModelFile: true);
    } else {
      await prefs.setString(_prefix('model'), file);
      state = state.copyWith(modelFile: file);
    }
  }

  Future<void> setExtraArgs(String args) async {
    await (await SharedPreferences.getInstance()).setString(_prefix('args'), args);
    state = state.copyWith(extraArgs: args);
  }

  Future<void> start() async {
    final path = state.path;
    if (path == null) {
      state = state.copyWith(message: '没找到 ${spec.label}，请先安装或手动选择程序位置。');
      return;
    }
    if (spec.needsModelFile && (state.modelFile ?? '').isEmpty) {
      state = state.copyWith(message: '先选择一个 GGUF 模型文件。');
      return;
    }
    // Already answering on its port: use it as is.
    if (await listModels(baseUrl) case final models?) {
      state = state.copyWith(phase: EnginePhase.running, models: models, clearMessage: true);
      _watch();
      await register();
      return;
    }
    if (await portInUse(port)) {
      state = state.copyWith(
        phase: EnginePhase.failed,
        message: '端口 $port 已被其他程序占用${spec.portEditable ? '，请换一个端口' : '（可能是另一个本地引擎）'}。',
      );
      return;
    }
    state = state.copyWith(phase: EnginePhase.starting, log: const [], clearMessage: true, startedHere: true);
    try {
      _run = await EngineRun.start(
        executable: path,
        args: spec.startArgs(port: port, modelFile: state.modelFile, extra: state.extraArgs),
        onOutput: () {
          if (ref.mounted && _run != null) state = state.copyWith(log: List.unmodifiable(_run!.log));
        },
        onExit: (code) {
          if (!ref.mounted) return;
          final detachedOk = spec.detaches && code == 0;
          if (detachedOk) return; // strata launch --no-tui returns; the server stays.
          if (state.phase == EnginePhase.stopping || state.phase == EnginePhase.stopped) return;
          state = state.copyWith(phase: EnginePhase.failed, message: '${spec.label} 已退出（代码 $code），见下方日志。');
        },
      );
    } catch (error) {
      state = state.copyWith(phase: EnginePhase.failed, message: '启动失败：$error');
      return;
    }
    // Wait for the port to answer: a big model takes a while to load.
    final deadline = DateTime.now().add(const Duration(minutes: 3));
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!ref.mounted) return;
      if (state.phase != EnginePhase.starting) return;
      final models = await listModels(baseUrl);
      if (models != null) {
        state = state.copyWith(phase: EnginePhase.running, models: models);
        _watch();
        await register();
        return;
      }
    }
    await _run?.stop();
    if (ref.mounted) {
      state = state.copyWith(phase: EnginePhase.failed, message: '三分钟内没有启动完成，已停止。见下方日志。');
    }
  }

  Future<void> stop() async {
    state = state.copyWith(phase: EnginePhase.stopping, clearMessage: true);
    _poll?.cancel();
    try {
      if (spec.stopArgs case final args? when state.path != null) {
        await EngineRun.start(executable: state.path!, args: args, onExit: (_) {});
      }
      await _run?.stop();
    } catch (_) {}
    _run = null;
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      if (await listModels(baseUrl, timeout: const Duration(seconds: 1)) == null) break;
    }
    if (!ref.mounted) return;
    final still = await listModels(baseUrl, timeout: const Duration(seconds: 1)) != null;
    state = state.copyWith(
      phase: still ? EnginePhase.running : EnginePhase.stopped,
      models: still ? null : const [],
      message: still ? '它还在运行：可能不是这里启动的，请在 ${spec.label} 里关闭。' : null,
      startedHere: false,
    );
  }

  /// Re-checks every 10 s while running, so a crash shows up.
  void _watch() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 10), (_) async {
      if (!ref.mounted || state.phase != EnginePhase.running) return;
      final models = await listModels(baseUrl);
      if (!ref.mounted) return;
      if (models == null) {
        _poll?.cancel();
        state = state.copyWith(phase: EnginePhase.stopped, models: const [], message: '${spec.label} 已停止。');
      } else if (!listEquals(models, state.models)) {
        state = state.copyWith(models: models);
      }
    });
  }

  Future<void> checkUpdate() async {
    final latest = await latestRelease(spec);
    if (!ref.mounted) return;
    state = latest == null
        ? state.copyWith(message: '暂时连不上 GitHub，稍后再试。')
        : state.copyWith(latest: latest, clearMessage: true);
  }

  /// Adds the running engine as a custom channel on the active DSH (or
  /// updates the one added before), with the models it lists.
  Future<void> register() async {
    if (!state.running) return;
    final actions = ref.read(providerActionsProvider);
    state = state.copyWith(registering: true, clearMessage: true);
    try {
      final found = await actions.discover(api: ProviderApi.openaiCompletions, baseUrl: baseUrl);
      final models = [
        for (final m in found.models)
          ProviderModelSpec(id: m.id, name: m.name, contextWindow: m.contextWindow, maxTokens: m.maxTokens),
      ];
      final snapshot = await ref.read(customProvidersProvider.future);
      final existing = snapshot?.providers.where((p) => p.id == state.channelId || p.baseUrl == found.baseUrl).firstOrNull;
      final channelId = await actions.save(
        ProviderDraft(name: spec.channelName, api: ProviderApi.openaiCompletions, baseUrl: found.baseUrl, models: models),
        existing: existing,
      );
      await (await SharedPreferences.getInstance()).setString(_prefix('channel'), channelId);
      ref.invalidate(modelCatalogProvider);
      if (ref.mounted) {
        state = state.copyWith(channelId: channelId, registering: false, message: '已加入模型渠道「${spec.channelName}」。');
      }
    } catch (error) {
      if (ref.mounted) {
        state = state.copyWith(
          registering: false,
          message: '引擎已运行，但没能加入模型渠道：${_reason(error)}。连上本机 DSH 后点「加入模型渠道」。',
        );
      }
    }
  }

  static String _reason(Object error) {
    final text = error.toString();
    return text.length > 120 ? '${text.substring(0, 120)}…' : text;
  }
}

final localEngineProvider = NotifierProvider.family<LocalEngineController, LocalEngineState, LocalEngineId>(
  LocalEngineController.new,
);

/// This computer's hardware, read once per app run.
final hardwareInfoProvider = FutureProvider<HardwareInfo>((ref) => probeHardware());
