/// Typed exceptions for the File Stalker versioning and tracking engine.
class VaultException implements Exception {
  final String message;
  final Object? cause;

  const VaultException(this.message, [this.cause]);

  @override
  String toString() => cause != null ? '$message ($cause)' : message;
}

class MissingFileException extends VaultException {
  final String path;
  const MissingFileException(this.path, [Object? cause])
      : super('File not found: $path', cause);
}

class FileLockedException extends VaultException {
  final String path;
  const FileLockedException(this.path, [Object? cause])
      : super('File is locked or in use by another process: $path', cause);
}

class FilePermissionException extends VaultException {
  final String path;
  const FilePermissionException(this.path, [Object? cause])
      : super('Permission denied accessing: $path', cause);
}

class DriveUnavailableException extends VaultException {
  final String path;
  const DriveUnavailableException(this.path, [Object? cause])
      : super('Drive or volume unavailable for: $path', cause);
}

class RepositoryAlreadyExistsException extends VaultException {
  const RepositoryAlreadyExistsException(String gameId)
      : super('Repository already exists for game: $gameId');
}

class RepositoryNotFoundException extends VaultException {
  const RepositoryNotFoundException(String repositoryId)
      : super('Repository not found: $repositoryId');
}

class BranchAlreadyExistsException extends VaultException {
  const BranchAlreadyExistsException(String branchName)
      : super('Branch already exists: $branchName');
}

class BranchNotFoundException extends VaultException {
  const BranchNotFoundException(String branchName)
      : super('Branch not found: $branchName');
}

class SnapshotNotFoundException extends VaultException {
  const SnapshotNotFoundException(String snapshotId)
      : super('Snapshot not found: $snapshotId');
}

class CorruptObjectException extends VaultException {
  final String hash;
  const CorruptObjectException(this.hash, [String? detail])
      : super('Corrupt or missing object $hash${detail != null ? ': $detail' : ''}');
}

class DirtyWorkingStateException extends VaultException {
  const DirtyWorkingStateException(String message) : super(message);
}
