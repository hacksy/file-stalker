import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:file_stalker/domain/models/game.dart';
import 'package:file_stalker/domain/models/game_pattern.dart';
import 'package:file_stalker/services/rom_tracker_helper.dart';

void main() {
  test('normalizeRomTitle strips region, revision, dump tags, and extensions', () {
    expect(
      RomTrackerHelper.normalizeRomTitle(
        'Legend of Zelda, The - A Link to the Past (USA) [!].srm',
      ),
      'Legend of Zelda, The - A Link to the Past',
    );
    expect(
      RomTrackerHelper.normalizeRomTitle(
        'Super Metroid (Japan, USA) (En,Ja).state1',
      ),
      'Super Metroid',
    );
    expect(
      RomTrackerHelper.normalizeRomTitle(
        'Pokemon - Emerald Version (USA, Europe) (Rev 1).sav',
      ),
      'Pokemon - Emerald Version',
    );
    expect(
      RomTrackerHelper.normalizeRomTitle('Chrono Trigger_slot2.ss0'),
      'Chrono Trigger',
    );
  });

  test('classifyFile separates battery saves, save states, config, and temp files', () {
    expect(
      RomTrackerHelper.classifyFile('saves/zelda.srm'),
      RomArtifactKind.batterySave,
    );
    expect(
      RomTrackerHelper.classifyFile('saves/pokemon.sav'),
      RomArtifactKind.batterySave,
    );
    expect(
      RomTrackerHelper.classifyFile('saves/mario.gci'),
      RomArtifactKind.batterySave,
    );
    expect(
      RomTrackerHelper.classifyFile('states/zelda.state3'),
      RomArtifactKind.saveState,
    );
    expect(
      RomTrackerHelper.classifyFile('states/ff7.p2s'),
      RomArtifactKind.saveState,
    );
    expect(
      RomTrackerHelper.classifyFile('retroarch.cfg'),
      RomArtifactKind.config,
    );
    expect(
      RomTrackerHelper.classifyFile('zelda.rtc'),
      RomArtifactKind.ignored,
    );
    expect(
      RomTrackerHelper.classifyFile('zelda.bak'),
      RomArtifactKind.ignored,
    );
  });

  test('inferSystem detects console from folder names and extensions', () {
    expect(
      RomTrackerHelper.inferSystem('/roms/snes/Super Metroid.srm'),
      'SNES',
    );
    expect(
      RomTrackerHelper.inferSystem(r'C:\Users\me\Documents\PCSX2\memcards\Mcd001.ps2'),
      'PS2',
    );
    expect(
      RomTrackerHelper.inferSystem('/saves/game.gci'),
      'GameCube',
    );
    expect(
      RomTrackerHelper.inferSystem('/saves/game.dsv'),
      'NDS',
    );
    expect(
      RomTrackerHelper.inferSystem('/saves/game.mcr'),
      'PS1',
    );
  });

  test('scanDirectory groups battery saves and save states by normalized title', () async {
    final tempDir = await Directory.systemTemp.createTemp('rom_scan_test_');
    try {
      final snesDir = Directory('${tempDir.path}/SNES');
      await snesDir.create(recursive: true);

      await File('${snesDir.path}/Super Metroid (USA).srm').writeAsString('sram');
      await File('${snesDir.path}/Super Metroid (USA).state1').writeAsString('st1');
      await File('${snesDir.path}/Super Metroid (USA).rtc').writeAsString('rtc');
      await File('${snesDir.path}/Chrono Trigger (USA).srm').writeAsString('ct');
      await File('${snesDir.path}/snes9x.cfg').writeAsString('cfg');

      final groups = await RomTrackerHelper.scanDirectory(tempDir);
      expect(groups.length, 2);

      expect(groups[0].normalizedTitle, 'Chrono Trigger');
      expect(groups[0].system, 'SNES');
      expect(groups[0].batterySaves.length, 1);
      expect(groups[0].saveStates, isEmpty);

      expect(groups[1].normalizedTitle, 'Super Metroid');
      expect(groups[1].system, 'SNES');
      expect(groups[1].batterySaves.length, 1);
      expect(groups[1].saveStates.length, 1);
      expect(groups[1].otherFiles, isEmpty);
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  });

  test('builtInPatterns includes emulator save directories across platforms', () {
    final emulatorPatterns = GamePatternDefinition.builtInPatterns
        .where((p) => p.provider == GameProviderType.emulator)
        .toList();
    expect(emulatorPatterns.length, greaterThanOrEqualTo(10));
    expect(
      emulatorPatterns.any((p) => p.gameName.contains('Dolphin')),
      isTrue,
    );
    expect(
      emulatorPatterns.any((p) => p.gameName.contains('PCSX2')),
      isTrue,
    );
    expect(
      emulatorPatterns.any((p) => p.gameName.contains('DuckStation')),
      isTrue,
    );
    expect(
      emulatorPatterns.any((p) => p.gameName.contains('PPSSPP')),
      isTrue,
    );
  });
}
