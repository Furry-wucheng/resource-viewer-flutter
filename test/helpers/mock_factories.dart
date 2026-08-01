import 'package:dart_smb2/dart_smb2.dart';
import 'package:mocktail/mocktail.dart';
import 'package:resource_viewer/shared/file_source/smb_file_source.dart';
import 'package:resource_viewer/shared/file_source/file_source.dart';
import 'package:resource_viewer/data/repositories/settings_repository.dart';

class MockSmbPoolClient extends Mock implements SmbPoolClient {}

class MockSmb2PoolHandle extends Mock implements Smb2PoolHandle {}

class MockFileSource extends Mock implements FileSource {}

class MockSettingsRepository extends Mock implements SettingsRepository {}
