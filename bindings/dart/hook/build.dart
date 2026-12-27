import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:crypto/crypto.dart';
import 'package:hooks/hooks.dart';
import 'package:wasmoffice/src/prebuilt_checksums.dart';

const String sdkVersion = '0.0.5';
const String assetName = 'package:wasmoffice/src/native_abi.dart';

(String platform, String ext, String libName)? _platformSpec(CodeConfig config) {
  final os = config.targetOS;
  final arch = config.targetArchitecture;
  if (os == OS.linux && arch == Architecture.x64) {
    return ('linux-x64', 'tar.gz', 'libwasmoffice_native.so');
  }
  if (os == OS.linux && arch == Architecture.arm64) {
    return ('linux-arm64', 'tar.gz', 'libwasmoffice_native.so');
  }
  if (os == OS.macOS && arch == Architecture.arm64) {
    return ('darwin-arm64', 'tar.gz', 'libwasmoffice_native.dylib');
  }
  if (os == OS.windows && arch == Architecture.x64) {
    return ('windows-x64', 'zip', 'wasmoffice_native.dll');
  }
  return null;
}

File? _findFile(Directory dir, String name) {
  if (!dir.existsSync()) return null;
  for (final entity in dir.listSync(recursive: true, followLinks: false)) {
    if (entity is File && entity.uri.pathSegments.last == name) {
      return entity;
    }
  }
  return null;
}

Future<void> main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) {
      return;
    }
    final (_, _, libNameForFallback) = _platformSpec(input.config.code) ??
        ('', '', '');
    final userLib = input.userDefines['native_lib'] as String?;
    final localOverride = (userLib != null && userLib.isNotEmpty)
        ? userLib
        : Platform.environment['WASMOFFICE_NATIVE_LIB'];
    if (localOverride != null && localOverride.isNotEmpty) {
      final file = File(localOverride);
      if (!file.existsSync()) {
        throw StateError('WASMOFFICE_NATIVE_LIB does not exist: $localOverride');
      }
      output.dependencies.add(file.uri);
      output.assets.code.add(
        CodeAsset(
          package: input.packageName,
          name: assetName,
          linkMode: DynamicLoadingBundled(),
          file: file.uri,
        ),
      );
      return;
    }

    final spec = _platformSpec(input.config.code);
    if (spec == null) {
      throw UnsupportedError(
        'Unsupported platform for WasmOffice native asset: '
        '${input.config.code.targetOS}/${input.config.code.targetArchitecture}',
      );
    }
    final (platform, ext, libName) = spec;
    final archiveName = 'wasmoffice-native-$platform.$ext';
    final expectedSha =
        Platform.environment['WASMOFFICE_NATIVE_SHA256']?.trim().toLowerCase() ??
            prebuiltArchiveChecksums[archiveName];
    if (expectedSha == null || expectedSha.length != 64) {
      if (libNameForFallback.isNotEmpty) {
        final monorepoLib = File.fromUri(
          input.packageRoot.resolve(
            '../../modules/ffi-native/_build/native/release/$libNameForFallback',
          ),
        );
        if (monorepoLib.existsSync()) {
          output.dependencies.add(monorepoLib.uri);
          output.assets.code.add(
            CodeAsset(
              package: input.packageName,
              name: assetName,
              linkMode: DynamicLoadingBundled(),
              file: monorepoLib.uri,
            ),
          );
          return;
        }
      }
      throw StateError(
        'Missing prebuilt SHA-256 for $archiveName. '
        'Provide hooks.user_defines.wasmoffice.native_lib for offline/local builds.',
      );
    }

    final outDir = Directory.fromUri(input.outputDirectory);
    final unpackDir = Directory('${outDir.path}/unpacked');
    var libFile = _findFile(unpackDir, libName);
    if (libFile == null) {
      final userUrl = input.userDefines['native_url'] as String?;
      final url = (userUrl != null && userUrl.isNotEmpty)
          ? userUrl
          : (Platform.environment['WASMOFFICE_NATIVE_URL'] ??
              'https://github.com/elliothux/wasmoffice/releases/download/v$sdkVersion/$archiveName');
      final archiveFile = File('${outDir.path}/$archiveName');
      archiveFile.parent.createSync(recursive: true);
      final client = HttpClient();
      try {
        final req = await client.getUrl(Uri.parse(url));
        final res = await req.close();
        if (res.statusCode != 200) {
          throw StateError('Download failed ($url): HTTP ${res.statusCode}');
        }
        final sink = archiveFile.openWrite();
        await res.pipe(sink);
      } finally {
        client.close();
      }

      final actualSha =
          sha256.convert(archiveFile.readAsBytesSync()).toString().toLowerCase();
      if (actualSha != expectedSha) {
        archiveFile.deleteSync();
        throw StateError(
          'SHA-256 mismatch for $archiveName: expected $expectedSha, got $actualSha',
        );
      }

      unpackDir.createSync(recursive: true);
      final ProcessResult extract;
      if (ext == 'zip' && Platform.isWindows) {
        extract = await Process.run('powershell', [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          "Expand-Archive -LiteralPath '${archiveFile.path.replaceAll("'", "''")}' "
              "-DestinationPath '${unpackDir.path.replaceAll("'", "''")}' -Force",
        ]);
      } else {
        extract = await Process.run('tar', [
          '-xzf',
          archiveFile.path,
          '-C',
          unpackDir.path,
        ]);
      }
      if (extract.exitCode != 0) {
        throw StateError('Failed to extract $archiveName: ${extract.stderr}');
      }
      archiveFile.deleteSync();
      libFile = _findFile(unpackDir, libName);
      if (libFile == null) {
        throw StateError('Extracted $archiveName missing $libName');
      }
    }

    output.assets.code.add(
      CodeAsset(
        package: input.packageName,
        name: assetName,
        linkMode: DynamicLoadingBundled(),
        file: libFile.uri,
      ),
    );
  });
}
