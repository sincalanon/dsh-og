import 'package:dsh_app/local_engines/engine_installer.dart';
import 'package:dsh_app/local_engines/engine_spec.dart';
import 'package:dsh_app/local_engines/hardware_probe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a real graphics card gets the Vulkan build, none gets the CPU build', () {
    expect(suggestedLlamaVariant(null), LlamaVariant.cpu);
    expect(
      suggestedLlamaVariant(const HardwareInfo(gpus: [GpuInfo(name: 'NVIDIA GeForce RTX 4070')])),
      LlamaVariant.vulkan,
    );
    expect(
      suggestedLlamaVariant(const HardwareInfo(gpus: [GpuInfo(name: 'AMD Radeon RX 7800 XT')])),
      LlamaVariant.vulkan,
    );
    expect(
      suggestedLlamaVariant(const HardwareInfo(gpus: [GpuInfo(name: 'Intel(R) Arc(TM) Graphics')])),
      LlamaVariant.vulkan,
    );
    expect(
      suggestedLlamaVariant(const HardwareInfo(gpus: [GpuInfo(name: 'Microsoft Basic Display Adapter')])),
      LlamaVariant.cpu,
    );
  });

  test('variants name the Windows x64 release assets', () {
    expect(LlamaVariant.values.map((v) => 'llama-b1-bin-${v.asset}.zip'), [
      'llama-b1-bin-win-cuda-12.4-x64.zip',
      'llama-b1-bin-win-vulkan-x64.zip',
      'llama-b1-bin-win-cpu-x64.zip',
    ]);
  });

  test('only llama.cpp has no official installer script', () {
    expect(officialInstallerScript(localEngine(LocalEngineId.llamaCpp)), isNull);
    expect(officialInstallerScript(localEngine(LocalEngineId.magnitude)), contains('magnitude.dev/install.ps1'));
    expect(officialInstallerScript(localEngine(LocalEngineId.strata)), contains('Niko1221/Strata'));
  });
}
