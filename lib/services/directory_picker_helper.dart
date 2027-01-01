import 'package:file_picker/file_picker.dart';

/// Cross-platform directory picker wrapper using the non-deprecated
/// `FilePicker.pickDirectory()` API.
Future<String?> pickDirectoryPath({String? dialogTitle}) async {
  final uri = await FilePicker.pickDirectory(dialogTitle: dialogTitle);
  if (uri == null) return null;
  if (uri.scheme == 'file') {
    return uri.toFilePath();
  }
  return uri.toString();
}
