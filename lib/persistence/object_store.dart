import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../domain/exceptions/vault_exceptions.dart';

/// Content-addressed binary object store using SHA-256.
///
/// Stores each unique file content once under `objects/<2-char-prefix>/<hash>`.
/// Supports transparent optional zlib compression for compressible non-image
/// files using a 4-byte `FSZ1` magic header while keeping SHA-256 keyed to the
/// original uncompressed bytes.
class ObjectStore {
  static const List<int> compressionMagic = [0x46, 0x53, 0x5A, 0x31]; // "FSZ1"

  static const Set<String> _imageExtensions = {
    '.png',
    '.jpg',
    '.jpeg',
    '.webp',
    '.gif',
    '.bmp',
    '.ico',
  };

  static const Set<String> _alreadyCompressedExtensions = {
    '.zip',
    '.7z',
    '.rar',
    '.gz',
    '.bz2',
    '.xz',
    '.zst',
    '.chd',
    '.cso',
    '.rvz',
    '.mp4',
    '.mkv',
    '.webm',
    '.mp3',
    '.ogg',
    '.flac',
  };

  final Directory objectsDir;

  ObjectStore(this.objectsDir);

  static bool shouldCompressPath(String filePath) {
    final ext = p.extension(filePath).toLowerCase();
    if (_imageExtensions.contains(ext)) return false;
    if (_alreadyCompressedExtensions.contains(ext)) return false;
    return true;
  }

  static bool _hasMagic(List<int> bytes) {
    if (bytes.length < compressionMagic.length) return false;
    for (var i = 0; i < compressionMagic.length; i++) {
      if (bytes[i] != compressionMagic[i]) return false;
    }
    return true;
  }

  static Uint8List _encodeCompressed(List<int> rawBytes) {
    final compressed = zlib.encode(rawBytes);
    final out = Uint8List(compressionMagic.length + compressed.length);
    out.setAll(0, compressionMagic);
    out.setAll(compressionMagic.length, compressed);
    return out;
  }

  static Uint8List _decodeIfCompressed(Uint8List storedBytes) {
    if (!_hasMagic(storedBytes)) return storedBytes;
    final payload = storedBytes.sublist(compressionMagic.length);
    return Uint8List.fromList(zlib.decode(payload));
  }

  Future<void> ensureInitialized() async {
    if (!await objectsDir.exists()) {
      await objectsDir.create(recursive: true);
    }
  }

  String objectPathForHash(String sha256Hash) {
    if (sha256Hash.length < 4) {
      throw CorruptObjectException(sha256Hash, 'Invalid SHA-256 hash length');
    }
    final prefix = sha256Hash.substring(0, 2);
    return p.join(objectsDir.path, prefix, sha256Hash);
  }

  Future<bool> hasObject(String sha256Hash) async {
    return File(objectPathForHash(sha256Hash)).exists();
  }

  /// Computes SHA-256 of a file using chunked streaming.
  static Future<String> computeFileHash(File file) async {
    if (!await file.exists()) {
      throw MissingFileException(file.path);
    }
    try {
      final digest = await sha256.bind(file.openRead()).first;
      return digest.toString();
    } on FileSystemException catch (e) {
      throw _classifyFileSystemException(file.path, e);
    }
  }

  static String computeBytesHash(List<int> bytes) {
    return sha256.convert(bytes).toString();
  }

  static String computeStringHash(String input) {
    return sha256.convert(utf8.encode(input)).toString();
  }

  /// Stores [sourceFile] into the content-addressed object store and returns
  /// its SHA-256 hash and original uncompressed byte size.
  ///
  /// When [compress] is true (default for new games), compressible non-image
  /// files are zlib-compressed with an `FSZ1` header if doing so saves at least
  /// 10% space. Images and archives are always stored raw so `Image.file`
  /// thumbnails and previews remain zero-overhead.
  Future<({String hash, int size})> storeFile(
    File sourceFile, {
    bool compress = false,
  }) async {
    await ensureInitialized();
    if (!await sourceFile.exists()) {
      throw MissingFileException(sourceFile.path);
    }

    try {
      final stat = await sourceFile.stat();
      final hash = await computeFileHash(sourceFile);
      final targetPath = objectPathForHash(hash);
      final targetFile = File(targetPath);

      if (!await targetFile.exists()) {
        await targetFile.parent.create(recursive: true);
        final tempFile = File(
          '$targetPath.tmp.${DateTime.now().microsecondsSinceEpoch}',
        );
        try {
          if (compress &&
              shouldCompressPath(sourceFile.path) &&
              stat.size <= 32 * 1024 * 1024) {
            final rawBytes = await sourceFile.readAsBytes();
            final encoded = _encodeCompressed(rawBytes);
            if (encoded.length < (rawBytes.length * 0.9)) {
              await tempFile.writeAsBytes(encoded, flush: true);
            } else {
              await sourceFile.copy(tempFile.path);
            }
          } else {
            await sourceFile.copy(tempFile.path);
          }
          await tempFile.rename(targetPath);
        } catch (e) {
          if (await tempFile.exists()) {
            await tempFile.delete();
          }
          rethrow;
        }
      }

      return (hash: hash, size: stat.size);
    } on VaultException {
      rethrow;
    } on FileSystemException catch (e) {
      throw _classifyFileSystemException(sourceFile.path, e);
    }
  }

  /// Returns `true` if the stored blob for [sha256Hash] uses `FSZ1` compression.
  Future<bool> isCompressedObject(String sha256Hash) async {
    final objFile = File(objectPathForHash(sha256Hash));
    if (!await objFile.exists()) return false;
    final raf = await objFile.open(mode: FileMode.read);
    try {
      final header = await raf.read(compressionMagic.length);
      return _hasMagic(header);
    } finally {
      await raf.close();
    }
  }

  /// Reads raw (decompressed if needed) bytes for [sha256Hash] and verifies
  /// its SHA-256 integrity.
  Future<Uint8List> readObjectBytes(String sha256Hash) async {
    final objFile = File(objectPathForHash(sha256Hash));
    if (!await objFile.exists()) {
      throw CorruptObjectException(sha256Hash, 'Object missing from store');
    }
    final storedBytes = await objFile.readAsBytes();
    final bytes = _decodeIfCompressed(storedBytes);
    final actualHash = computeBytesHash(bytes);
    if (actualHash != sha256Hash) {
      throw CorruptObjectException(
        sha256Hash,
        'Hash mismatch: expected $sha256Hash, got $actualHash',
      );
    }
    return bytes;
  }

  /// Verifies that the stored object exists and matches its SHA-256 hash
  /// (transparently decompressing `FSZ1` blobs if necessary).
  Future<bool> verifyObject(String sha256Hash) async {
    final objFile = File(objectPathForHash(sha256Hash));
    if (!await objFile.exists()) return false;
    try {
      if (await isCompressedObject(sha256Hash)) {
        final raw = await readObjectBytes(sha256Hash);
        return computeBytesHash(raw) == sha256Hash;
      }
      final actualHash = await computeFileHash(objFile);
      return actualHash == sha256Hash;
    } catch (_) {
      return false;
    }
  }

  /// Deletes the stored object for [sha256Hash] if it exists.
  Future<bool> deleteObject(String sha256Hash) async {
    final objFile = File(objectPathForHash(sha256Hash));
    if (await objFile.exists()) {
      await objFile.delete();
      return true;
    }
    return false;
  }

  /// Lists all SHA-256 object hashes currently stored on disk.
  Future<List<String>> listObjectHashes() async {
    if (!await objectsDir.exists()) return const [];
    final hashes = <String>[];
    await for (final entity in objectsDir.list(recursive: true)) {
      if (entity is File) {
        final name = p.basename(entity.path);
        if (name.length == 64 && RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(name)) {
          hashes.add(name.toLowerCase());
        }
      }
    }
    return hashes;
  }

  /// Restores the object [sha256Hash] to [destinationPath] atomically,
  /// preserving exact uncompressed binary contents.
  Future<void> restoreObjectToPath(
    String sha256Hash,
    String destinationPath,
  ) async {
    final objFile = File(objectPathForHash(sha256Hash));
    if (!await objFile.exists()) {
      throw CorruptObjectException(sha256Hash, 'Object missing from store');
    }

    final compressed = await isCompressedObject(sha256Hash);
    final destFile = File(destinationPath);
    try {
      if (!await destFile.parent.exists()) {
        await destFile.parent.create(recursive: true);
      }
      final tempFile = File(
        '$destinationPath.restore_tmp.${DateTime.now().microsecondsSinceEpoch}',
      );
      try {
        if (compressed) {
          final rawBytes = await readObjectBytes(sha256Hash); // verifies SHA-256
          await tempFile.writeAsBytes(rawBytes, flush: true);
        } else {
          final actualHash = await computeFileHash(objFile);
          if (actualHash != sha256Hash) {
            throw CorruptObjectException(
              sha256Hash,
              'Corrupt object in store (hash mismatch)',
            );
          }
          await objFile.copy(tempFile.path);
        }
        if (await destFile.exists()) {
          await destFile.delete();
        }
        await tempFile.rename(destinationPath);
      } catch (e) {
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
        rethrow;
      }
    } on FileSystemException catch (e) {
      throw _classifyFileSystemException(destinationPath, e);
    }
  }

  /// Migrates existing raw (uncompressed) blobs in [objectsDir] to `FSZ1`
  /// zlib compression when doing so saves at least 10% space.
  ///
  /// Skips hashes in [skipHashes] (e.g., images/screenshots so `Image.file`
  /// thumbnails continue to read raw bytes directly) and leaves any
  /// incompressible blobs untouched.
  Future<({int migratedCount, int bytesSaved})> migrateToCompressed({
    Set<String> skipHashes = const {},
  }) async {
    final hashes = await listObjectHashes();
    var migrated = 0;
    var saved = 0;

    for (final hash in hashes) {
      if (skipHashes.contains(hash)) continue;
      if (await isCompressedObject(hash)) continue;

      final targetPath = objectPathForHash(hash);
      final targetFile = File(targetPath);
      final len = await targetFile.length();
      if (len == 0 || len > 32 * 1024 * 1024) continue;

      final rawBytes = await targetFile.readAsBytes();
      final encoded = _encodeCompressed(rawBytes);
      if (encoded.length >= (rawBytes.length * 0.9)) continue;

      final tempFile = File(
        '$targetPath.mig.${DateTime.now().microsecondsSinceEpoch}',
      );
      try {
        await tempFile.writeAsBytes(encoded, flush: true);
        await tempFile.rename(targetPath);
        migrated++;
        saved += rawBytes.length - encoded.length;
      } catch (e) {
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
        rethrow;
      }
    }

    return (migratedCount: migrated, bytesSaved: saved);
  }

  static VaultException _classifyFileSystemException(
    String path,
    FileSystemException e,
  ) {
    final code = e.osError?.errorCode;
    if (Platform.isWindows) {
      // Windows error codes:
      // 2 = ERROR_FILE_NOT_FOUND, 3 = ERROR_PATH_NOT_FOUND
      // 5 = ERROR_ACCESS_DENIED
      // 15 = ERROR_INVALID_DRIVE, 21 = ERROR_NOT_READY
      // 32 = ERROR_SHARING_VIOLATION, 33 = ERROR_LOCK_VIOLATION
      if (code == 2 || code == 3) {
        return MissingFileException(path, e);
      }
      if (code == 32 || code == 33) {
        return FileLockedException(path, e);
      }
      if (code == 5) {
        return FilePermissionException(path, e);
      }
      if (code == 15 || code == 21) {
        return DriveUnavailableException(path, e);
      }
    } else {
      // POSIX (macOS / Linux / Android) errno values:
      // 1 = EPERM, 2 = ENOENT, 13 = EACCES, 11/35 = EAGAIN/EWOULDBLOCK
      if (code == 2) {
        return MissingFileException(path, e);
      }
      if (code == 1 || code == 13) {
        return FilePermissionException(path, e);
      }
      if (code == 11 || code == 35) {
        return FileLockedException(path, e);
      }
    }
    return VaultException('Filesystem error on $path: ${e.message}', e);
  }
}
