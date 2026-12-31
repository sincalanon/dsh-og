// 本地引擎: llama.cpp, Magnitude and Strata on this computer. The section sits
// at the top of 模型渠道 and behind 设置 › 本地引擎; each engine has its own page
// to find it, start and stop it, see its log, check for a new release, and hand
// it to the chat as a channel.

import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../local_engines/engine_installer.dart';
import '../../local_engines/engine_spec.dart';
import '../../local_engines/hardware_probe.dart';
import '../../local_engines/local_engines_state.dart';
import '../settings/settings_widgets.dart';
import '../shell/page_frame.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

String _phaseLabel(LocalEngineState s, LocalEngineSpec spec) => switch (s.phase) {
  EnginePhase.unknown => '检查中…',
  EnginePhase.missing => '未安装',
  EnginePhase.stopped => '已停止',
  EnginePhase.starting => '启动中…',
  EnginePhase.running => '运行中 · ${spec.portEditable ? (s.port ?? spec.defaultPort) : spec.defaultPort}',
  EnginePhase.stopping => '停止中…',
  EnginePhase.failed => s.message?.startsWith('安装失败') == true ? '安装失败' : '启动失败',
  EnginePhase.installing => s.path == null ? '安装中…' : '更新中…',
};

Future<void> _open(BuildContext context, String url) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    if (await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication)) return;
  } catch (_) {}
  await Clipboard.setData(ClipboardData(text: url));
  messenger?.showSnackBar(const SnackBar(content: Text('没能打开浏览器，网址已复制')));
}

/// The three engines, one row each, with their state on the right.
class LocalEnginesSection extends ConsumerWidget {
  const LocalEnginesSection({super.key, this.title = '本地引擎'});

  final String? title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = DshColors.of(context);
    return SettingsSection(
      title: title,
      footer: const Text('在这台电脑上运行开源推理引擎。启动后自动加入模型渠道，在「选择模型」里就能用；不影响云端模型。'),
      children: [
        for (final spec in localEngines)
          Builder(
            builder: (context) {
              final s = ref.watch(localEngineProvider(spec.id));
              final tone = switch (s.phase) {
                EnginePhase.running => colors.success,
                EnginePhase.failed => colors.warning,
                _ => colors.textTertiary,
              };
              return SettingsTile(
                key: ValueKey('local-engine-${spec.key}'),
                icon: AppIcons.engine,
                title: spec.label,
                subtitle: spec.note,
                value: Text(_phaseLabel(s, spec), style: TextStyle(color: tone)),
                onTap: () =>
                    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => LocalEnginePage(id: spec.id))),
              );
            },
          ),
      ],
    );
  }
}

/// 设置 › 本地引擎: this computer's hardware, then the engines.
class LocalEnginesPage extends StatelessWidget {
  const LocalEnginesPage({super.key});

  static Route<void> route() => MaterialPageRoute<void>(builder: (_) => const LocalEnginesPage());

  @override
  Widget build(BuildContext context) => AppPage.list(
    title: '本地引擎',
    subtitle: const Text('llama.cpp · Magnitude · Strata'),
    children: const [HardwareCard(), LocalEnginesSection(title: null)],
  );
}

/// CPU, memory, graphics and disk, with one line of advice.
class HardwareCard extends ConsumerWidget {
  const HardwareCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = ref.watch(hardwareInfoProvider);
    return SettingsSection(
      title: '本机配置',
      children: switch (info) {
        AsyncData(value: final hw) => [
          SettingsTile(title: '处理器', subtitle: _cpuLine(hw)),
          SettingsTile(title: '内存', value: Text(hw.memoryBytes == null ? '未知' : formatGb(hw.memoryBytes!))),
          for (final g in hw.gpus)
            SettingsTile(title: '显卡', subtitle: g.name, value: Text(g.vramBytes == null ? '' : formatGb(g.vramBytes!))),
          if (hw.disks.isNotEmpty)
            SettingsTile(
              title: '磁盘剩余',
              subtitle: [for (final d in hw.disks) '${d.drive} ${formatGb(d.freeBytes)}'].join(' · '),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(SettingsMetrics.inset, 8, SettingsMetrics.inset, 14),
            child: Text(hw.advice, style: Theme.of(context).textTheme.bodyMedium),
          ),
        ],
        AsyncError() => [const SettingsTile(title: '没能读取本机配置')],
        _ => [const SettingsTile(title: '正在读取本机配置…')],
      },
    );
  }

  static String _cpuLine(HardwareInfo hw) {
    final parts = [hw.cpu ?? '未知', if (hw.cores != null) '${hw.cores} 核', if (hw.threads != null) '${hw.threads} 线程'];
    return parts.join(' · ');
  }
}

/// One engine: where it is, how it starts, start / stop, log, updates.
class LocalEnginePage extends ConsumerStatefulWidget {
  const LocalEnginePage({super.key, required this.id});

  final LocalEngineId id;

  @override
  ConsumerState<LocalEnginePage> createState() => _LocalEnginePageState();
}

class _LocalEnginePageState extends ConsumerState<LocalEnginePage> {
  late final _port = TextEditingController();
  late final _args = TextEditingController();
  bool _filled = false;

  LocalEngineSpec get spec => localEngine(widget.id);
  LocalEngineController get _engine => ref.read(localEngineProvider(widget.id).notifier);

  @override
  void dispose() {
    _port.dispose();
    _args.dispose();
    super.dispose();
  }

  Future<void> _pickExecutable() async {
    final file = await FilePicker.pickFile(dialogTitle: '选择 ${spec.label} 程序', type: FileType.any);
    if (file?.path case final path?) await _engine.setPath(path);
  }

  Future<void> _pickModel() async {
    final file = await FilePicker.pickFile(
      dialogTitle: '选择 GGUF 模型文件',
      type: FileType.custom,
      allowedExtensions: const ['gguf'],
    );
    if (file?.path case final path?) await _engine.setModelFile(path);
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(localEngineProvider(widget.id));
    final colors = DshColors.of(context);
    final theme = Theme.of(context);
    if (!_filled && s.phase != EnginePhase.unknown) {
      _filled = true;
      _port.text = '${s.port ?? spec.defaultPort}';
      _args.text = s.extraArgs;
    }
    final canEdit = !s.running && !s.busy;
    return AppPage.list(
      title: spec.label,
      subtitle: Text('${spec.note} · ${spec.license}'),
      children: [
        SettingsSection(
          children: [
            SettingsTile(
              title: '状态',
              value: Text(
                _phaseLabel(s, spec),
                style: TextStyle(
                  color: s.running ? colors.success : (s.phase == EnginePhase.failed ? colors.warning : null),
                ),
              ),
            ),
            if (s.message case final message?)
              Padding(
                padding: const EdgeInsets.fromLTRB(SettingsMetrics.inset, 4, SettingsMetrics.inset, 10),
                child: Text(message, style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary)),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(SettingsMetrics.inset, 6, SettingsMetrics.inset, 14),
              child: Row(
                children: [
                  Expanded(
                    child: s.running || s.phase == EnginePhase.stopping
                        ? OutlinedButton.icon(
                            key: const ValueKey('local-engine-stop'),
                            onPressed: s.busy ? null : () => unawaited(_engine.stop()),
                            icon: const Icon(AppIcons.stop, size: 18),
                            label: const Text('停止'),
                          )
                        : FilledButton.icon(
                            key: const ValueKey('local-engine-start'),
                            onPressed: s.busy || s.path == null ? null : () => unawaited(_engine.start()),
                            icon: const Icon(AppIcons.play, size: 18),
                            label: Text(s.phase == EnginePhase.starting ? '启动中…' : '启动'),
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: s.running && !s.registering ? () => unawaited(_engine.register()) : null,
                      child: Text(s.registering ? '正在加入…' : '加入模型渠道'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (s.running && s.models.isNotEmpty)
          SettingsSection(
            title: '可用模型',
            children: [for (final m in s.models) SettingsTile(title: m)],
          ),
        _InstallSection(id: widget.id),
        SettingsSection(
          title: '程序',
          footer: Text(
            s.path == null
                ? '没找到 ${spec.executables.first}。可以一键安装，或手动选择它的位置。'
                : s.pathFound
                ? '自动找到的位置。'
                : '手动选择的位置。',
          ),
          children: [
            SettingsTile(
              icon: AppIcons.folder,
              title: '程序位置',
              subtitle: s.path ?? '未找到',
              onTap: canEdit ? () => unawaited(_pickExecutable()) : null,
            ),
            if (s.path != null && !s.pathFound)
              SettingsTile(title: '改回自动查找', onTap: canEdit ? () => unawaited(_engine.setPath(null)) : null),
            if (spec.needsModelFile)
              SettingsTile(
                icon: AppIcons.folder,
                title: '模型文件（GGUF）',
                subtitle: s.modelFile ?? '未选择',
                onTap: canEdit ? () => unawaited(_pickModel()) : null,
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(SettingsMetrics.inset, 8, SettingsMetrics.inset, 4),
              child: TextField(
                controller: _port,
                enabled: canEdit && spec.portEditable,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: '端口',
                  helperText: spec.portEditable ? '默认 ${spec.defaultPort}' : '${spec.label} 固定使用 ${spec.defaultPort}',
                ),
                onChanged: (text) {
                  final port = int.tryParse(text);
                  if (port != null) unawaited(_engine.setPort(port));
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(SettingsMetrics.inset, 8, SettingsMetrics.inset, 14),
              child: TextField(
                controller: _args,
                enabled: canEdit,
                decoration: InputDecoration(
                  labelText: '附加启动参数（可选）',
                  helperText: spec.id == LocalEngineId.llamaCpp ? '例如 -ngl 99 -c 8192' : null,
                ),
                onChanged: (text) => unawaited(_engine.setExtraArgs(text)),
              ),
            ),
          ],
        ),
        SettingsSection(
          title: '版本',
          children: [
            SettingsTile(title: '当前版本', value: Text(s.version ?? (s.path == null ? '未安装' : '未知'))),
            SettingsTile(
              title: '最新版本',
              value: Text(
                s.latest == null ? '未检查' : (s.updateAvailable ? '${s.latest!.tag} · 有新版本' : s.latest!.tag),
                style: TextStyle(color: s.updateAvailable ? colors.success : null),
              ),
              onTap: () => unawaited(_engine.checkUpdate()),
            ),
            SettingsTile(icon: AppIcons.refresh, title: '检查更新', onTap: () => unawaited(_engine.checkUpdate())),
            SettingsTile(
              icon: AppIcons.download,
              title: s.updateAvailable || s.path == null ? '去官方页面下载' : '官方发布页',
              subtitle: spec.releasesUrl.replaceFirst('https://', ''),
              trailing: Icon(AppIcons.openExternal, size: 18, color: colors.textTertiary),
              onTap: () => unawaited(_open(context, s.latest?.url ?? spec.releasesUrl)),
            ),
            SettingsTile(
              icon: AppIcons.refresh,
              title: '重新检测',
              onTap: s.busy ? null : () => unawaited(_engine.refresh()),
            ),
          ],
        ),
        if (s.log.isNotEmpty)
          SettingsSection(
            title: '运行日志',
            children: [
              Padding(
                padding: const EdgeInsets.all(SettingsMetrics.inset),
                child: SelectableText(
                  s.log.length > 40 ? s.log.sublist(s.log.length - 40).join('\n') : s.log.join('\n'),
                  style: AppType.monoLabel(color: colors.textTertiary).copyWith(fontSize: 12),
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// 一键安装 / 更新 (Windows): llama.cpp's build for this computer, or the
/// official installer of Magnitude and Strata.
class _InstallSection extends ConsumerWidget {
  const _InstallSection({required this.id});

  final LocalEngineId id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!Platform.isWindows) return const SizedBox.shrink();
    final spec = localEngine(id);
    final s = ref.watch(localEngineProvider(id));
    final engine = ref.read(localEngineProvider(id).notifier);
    final colors = DshColors.of(context);
    final theme = Theme.of(context);
    final installed = s.path != null;
    final installing = s.phase == EnginePhase.installing;
    final hw = ref.watch(hardwareInfoProvider).value;
    final suggested = suggestedLlamaVariant(hw);
    final variant = s.variant ?? suggested;
    final hasNvidia = hw?.gpus.any((g) => g.name.toLowerCase().contains('nvidia')) ?? false;
    final String action;
    if (!installed) {
      action = '一键安装';
    } else if (s.updateAvailable) {
      action = '更新到 ${s.latest!.tag}';
    } else {
      action = spec.id == LocalEngineId.llamaCpp ? '重新安装最新版' : '运行官方安装程序（更新）';
    }
    return SettingsSection(
      title: installed ? '更新' : '安装',
      footer: Text(
        spec.id == LocalEngineId.llamaCpp
            ? '从 GitHub 下载 llama.cpp 官方 Windows 版，放在本机用户目录（dsh-og\\engines），只保留最新一份；GitHub 连不上时自动换加速线路。${s.running ? '更新时会先停止，装好后再启动。' : ''}'
            : '运行 ${spec.label} 官方安装脚本（PowerShell，无需管理员权限），已安装时会原地更新。${s.running ? '更新时会先停止，装好后再启动。' : ''}',
      ),
      children: [
        if (spec.id == LocalEngineId.llamaCpp)
          for (final v in LlamaVariant.values)
            if (v != LlamaVariant.cuda || hasNvidia || variant == LlamaVariant.cuda)
              SettingsTile(
                key: ValueKey('llama-variant-${v.name}'),
                title: v.label,
                subtitle: v == suggested ? '推荐给这台电脑' : null,
                trailing: v == variant ? Icon(AppIcons.selected, size: 18, color: colors.success) : null,
                onTap: installing ? null : () => unawaited(engine.setVariant(v)),
              ),
        if (installing && s.progress != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(SettingsMetrics.inset, 10, SettingsMetrics.inset, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                LinearProgressIndicator(value: s.progress!.fraction),
                const SizedBox(height: 6),
                Text(
                  s.progress!.step,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(SettingsMetrics.inset, 10, SettingsMetrics.inset, 14),
          child: FilledButton.icon(
            key: const ValueKey('local-engine-install'),
            onPressed: s.busy ? null : () => unawaited(engine.install()),
            icon: const Icon(AppIcons.download, size: 18),
            label: Text(installing ? (installed ? '更新中…' : '安装中…') : action),
          ),
        ),
      ],
    );
  }
}
