import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../domain/exceptions/vault_exceptions.dart';

/// Content-addressed binary object store using SHA-256.
///
/// Stores each unique file content once under `objects/<2-char-prefix>/<hash>`,
/// preserving exact binary contents without transformation.
class ObjectStore {
  final Directory objectsDir;

  ObjectStore(this.objectsDir);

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
  /// its SHA-256 hash and byte size.
  ///
  /// If an object with the same hash already exists, it is not rewritten.
  Future<({String hash, int size})> storeFile(File sourceFile) async {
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
        final tempFile = File('$targetPath.tmp.${DateTime.now().microsecondsSinceEpoch}');
        try {
          await sourceFile.copy(tempFile.path);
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

  /// Reads raw bytes for [sha256Hash] and verifies its SHA-256 integrity.
  Future<Uint8List> readObjectBytes(String sha256Hash) async {
    final objFile = File(objectPathForHash(sha256Hash));
    if (!await objFile.exists()) {
      throw CorruptObjectException(sha256Hash, 'Object missing from store');
    }
    final bytes = await objFile.readAsBytes();
    final actualHash = computeBytesHash(bytes);
    if (actualHash != sha256Hash) {
      throw CorruptObjectException(
        sha256Hash,
        'Hash mismatch: expected $sha256Hash, got $actualHash',
      );
    }
    return bytes;
  }

  /// Verifies that the stored object exists and matches its SHA-256 hash.
  Future<bool> verifyObject(String sha256Hash) async {
    final objFile = File(objectPathForHash(sha256Hash));
    if (!await objFile.exists()) return false;
    final actualHash = await computeFileHash(objFile);
    return actualHash == sha256Hash;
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
  /// preserving exact binary contents.
  Future<void> restoreObjectToPath(
    String sha256Hash,
    String destinationPath,
  ) async {
    final objFile = File(objectPathForHash(sha256Hash));
    if (!await objFile.exists()) {
      throw CorruptObjectException(sha256Hash, 'Object missing from store');
    }

    // Verify integrity before overwriting user's file.
    final actualHash = await computeFileHash(objFile);
    if (actualHash != sha256Hash) {
      throw CorruptObjectException(
        sha256Hash,
        'Corrupt object in store (hash mismatch)',
      );
    }

    final destFile = File(destinationPath);
    try {
      if (!await destFile.parent.exists()) {
        await destFile.parent.create(recursive: true);
      }
      final tempFile = File(
        '$destinationPath.restore_tmp.${DateTime.now().microsecondsSinceEpoch}',
      );
      try {
        await objFile.copy(tempFile.path);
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
