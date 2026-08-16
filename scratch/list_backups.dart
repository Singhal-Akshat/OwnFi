import 'dart:convert';
import 'dart:io';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:googleapis_auth/auth_io.dart' as auth;
import 'package:http/http.dart' as http;

Future<void> main() async {
  final clientSecretFile = File('client_secret.json');
  if (!await clientSecretFile.exists()) {
    print('client_secret.json not found in the root folder.');
    return;
  }

  final jsonContent = await clientSecretFile.readAsString();
  final config = jsonDecode(jsonContent);
  final oauthParams = config['installed'] ?? config['web'];
  if (oauthParams == null) {
    print('Invalid client_secret.json format.');
    return;
  }

  final String clientId = oauthParams['client_id'];
  final String? clientSecret = oauthParams['client_secret'];

  final client = http.Client();
  try {
    final credentials = await auth.obtainAccessCredentialsViaUserConsent(
      auth.ClientId(clientId, clientSecret),
      [drive.DriveApi.driveAppdataScope],
      client,
      (url) {
        print('\n======================================================');
        print('Please open the following link in your web browser to authenticate:');
        print(url);
        print('======================================================\n');
      },
    );

    final driveApi = drive.DriveApi(auth.authenticatedClient(client, credentials));
    final list = await driveApi.files.list(
      spaces: 'appDataFolder',
      $fields: 'files(id, name, modifiedTime, size)',
    );

    print('\n--- Google Drive AppData Folder Files ---');
    if (list.files == null || list.files!.isEmpty) {
      print('No files found.');
    } else {
      for (var file in list.files!) {
        print('Name:          ${file.name}');
        print('ID:            ${file.id}');
        print('Modified Time: ${file.modifiedTime}');
        print('Size:          ${file.size != null ? (int.parse(file.size!) / 1024).toStringAsFixed(2) + " KB" : "Unknown"}');
        print('-----------------------------------------');
      }
    }
  } catch (e) {
    print('Error: $e');
  } finally {
    client.close();
  }
}
