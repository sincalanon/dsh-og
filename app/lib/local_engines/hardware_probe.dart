// This computer's CPU, memory, graphics and disk, read once for the local
// engines page, with a plain sentence on what size of model fits.
//
// Windows: one PowerShell CIM query; nvidia-smi for the real VRAM (Win32's
// AdapterRAM stops at 4 GB). Elsewhere what Dart can see.

import 'dart:convert';
import 'dart:io';

class GpuInfo {
  const GpuInfo({required this.name, this.vramBytes});
  final String name;
  final int? vramBytes;
}

class DiskInfo {
  const DiskInfo({required this.drive, required this.freeBytes, required this.sizeBytes});
  final String drive;
  final int freeBytes;
  final int sizeBytes;
}

class HardwareInfo {
  const HardwareInfo({
    this.cpu,
    this.cores,
    this.threads,
    this.memoryBytes,
    this.gpus = const [],
    this.disks = const [],
  });

  final String? cpu;
  final int? cores;
  final int? threads;
  final int? memoryBytes;
  final List<GpuInfo> gpus;
  final List<DiskInfo> disks;

  /// The largest VRAM among the cards, when known.
  int? get bestVram {
    int? best;
    for (final g in gpus) {
      final v = g.vramBytes;
      if (v != null && (best == null || v > best)) best = v;
    }
    return best;
  }

  bool get hasDedicatedGpu => gpus.any((g) {
    final n = g.name.toLowerCase();
    return n.contains('nvidia') || n.contains('geforce') || n.contains('rtx') || n.contains('radeon rx');
  });

  /// One sentence of advice, e.g. 「8 GB 显存，建议 7B–8B 的 Q4 模型」.
  String get advice {
    final vram = bestVram;
    if (vram != null && hasDedicatedGpu) {
      final gb = vram / _gb;
      final size = gb >= 24
          ? '32B 的 Q4，或 14B 的 Q8'
          : gb >= 16
          ? '14B 的 Q4–Q6'
          : gb >= 11
          ? '12B–14B 的 Q4'
          : gb >= 7.5
          ? '7B–8B 的 Q4–Q5'
          : gb >= 5.5
          ? '4B 的 Q4–Q8'
          : '3B 以下的 Q4';
      return '${formatGb(vram)} 显存，建议 $size 模型，全部放进显卡最快。';
    }
    final mem = memoryBytes;
    if (mem == null) return '没能读到配置，可先试 3B–4B 的 Q4 模型。';
    final gb = mem / _gb;
    final size = gb >= 32
        ? '14B 的 Q4'
        : gb >= 16
        ? '7B–8B 的 Q4'
        : gb >= 8
        ? '3B–4B 的 Q4'
        : '1B–2B 的 Q4';
    return '没有独立显卡，用 CPU 推理：${formatGb(mem)} 内存建议 $size 模型，速度会慢一些。';
  }
}

const _gb = 1024 * 1024 * 1024;

String formatGb(int bytes) {
  final gb = bytes / _gb;
  return gb >= 10 ? '${gb.round()} GB' : '${(gb * 10).round() / 10} GB';
}

Future<HardwareInfo> probeHardware() async {
  if (Platform.isWindows) {
    try {
      return await _probeWindows();
    } catch (_) {}
  }
  return HardwareInfo(threads: Platform.numberOfProcessors);
}

const _cimScript = r'''
$ErrorActionPreference = 'SilentlyContinue'
$c = Get-CimInstance Win32_Processor | Select-Object -First 1 Name, NumberOfCores, NumberOfLogicalProcessors
$m = (Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory
$g = @(Get-CimInstance Win32_VideoController | Select-Object Name, AdapterRAM)
$d = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Select-Object DeviceID, FreeSpace, Size)
@{ cpu = $c; mem = $m; gpu = $g; disk = $d } | ConvertTo-Json -Depth 4 -Compress
''';

Future<HardwareInfo> _probeWindows() async {
  final result = await Process.run('powershell.exe', [
    '-NoProfile',
    '-NonInteractive',
    '-ExecutionPolicy',
    'Bypass',
    '-Command',
    _cimScript,
  ], stdoutEncoding: utf8).timeout(const Duration(seconds: 20));
  final json = jsonDecode((result.stdout as String).trim()) as Map<String, dynamic>;
  final cpu = json['cpu'] as Map<String, dynamic>?;
  final gpus = <GpuInfo>[
    for (final g in _list(json['gpu']))
      if (g is Map && g['Name'] is String)
        GpuInfo(name: (g['Name'] as String).trim(), vramBytes: _int(g['AdapterRAM'])),
  ];
  final smi = await _nvidiaSmi();
  final merged = <GpuInfo>[
    for (final g in gpus)
      if (smi[g.name] case final vram?) GpuInfo(name: g.name, vramBytes: vram) else g,
    for (final entry in smi.entries)
      if (!gpus.any((g) => g.name == entry.key)) GpuInfo(name: entry.key, vramBytes: entry.value),
  ];
  return HardwareInfo(
    cpu: (cpu?['Name'] as String?)?.trim(),
    cores: _int(cpu?['NumberOfCores']),
    threads: _int(cpu?['NumberOfLogicalProcessors']) ?? Platform.numberOfProcessors,
    memoryBytes: _int(json['mem']),
    gpus: merged,
    disks: [
      for (final d in _list(json['disk']))
        if (d is Map && d['DeviceID'] is String)
          DiskInfo(
            drive: d['DeviceID'] as String,
            freeBytes: _int(d['FreeSpace']) ?? 0,
            sizeBytes: _int(d['Size']) ?? 0,
          ),
    ],
  );
}

/// Card name → VRAM bytes from nvidia-smi; empty without an NVIDIA driver.
Future<Map<String, int>> _nvidiaSmi() async {
  try {
    final r = await Process.run('nvidia-smi', [
      '--query-gpu=name,memory.total',
      '--format=csv,noheader,nounits',
    ]).timeout(const Duration(seconds: 8));
    if (r.exitCode != 0) return const {};
    final out = <String, int>{};
    for (final line in (r.stdout as String).split('\n')) {
      final parts = line.split(',');
      if (parts.length < 2) continue;
      final mib = int.tryParse(parts[1].trim());
      if (mib != null) out[parts[0].trim()] = mib * 1024 * 1024;
    }
    return out;
  } catch (_) {
    return const {};
  }
}

List<dynamic> _list(Object? value) => value is List ? value : (value == null ? const [] : [value]);

int? _int(Object? value) => switch (value) {
  int v => v,
  double v => v.round(),
  String v => int.tryParse(v),
  _ => null,
};
