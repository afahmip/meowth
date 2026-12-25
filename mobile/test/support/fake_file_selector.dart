import 'package:file_selector_platform_interface/file_selector_platform_interface.dart';

// Stands in for the platform document picker, handing back whatever paths
// the test queues up.
class FakeFileSelector extends FileSelectorPlatform {
  List<String> paths = [];
  List<XTypeGroup>? lastTypeGroups;

  @override
  Future<XFile?> openFile({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    lastTypeGroups = acceptedTypeGroups;
    return paths.isEmpty ? null : XFile(paths.first);
  }

  @override
  Future<List<XFile>> openFiles({
    List<XTypeGroup>? acceptedTypeGroups,
    String? initialDirectory,
    String? confirmButtonText,
  }) async {
    lastTypeGroups = acceptedTypeGroups;
    return [for (final p in paths) XFile(p)];
  }
}
