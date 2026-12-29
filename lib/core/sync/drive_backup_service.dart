import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../database_service.dart';
import '../utils/encryption_helper.dart';
import 'google_auth_manager.dart';

class DriveBackupEntry {
  final String id;
  final String name;
  final DateTime modifiedTime;
  final int? sizeBytes;
  final bool isEncrypted;

  const DriveBackupEntry({
    required this.id,
    required this.name,
    required this.modifiedTime,
    required this.isEncrypted,
    this.sizeBytes,
  });
}

class DriveBackupService {
  static const int maxBackupsToKeep = 5;
  final GoogleAuthManager _authManager;
  final _storage = const FlutterSecureStorage();

  DriveBackupService(this._authManager);

  /// Lists all Money Tracker database backups in Google Drive appDataFolder, newest first.
  Future<List<DriveBackupEntry>> _listBackupFiles(drive.DriveApi driveApi) async {
    final list = await driveApi.files.list(
      q: "name contains 'money_tracker_backup' and parents in 'appDataFolder'",
      spaces: 'appDataFolder',
      $fields: 'files(id, name, modifiedTime, size)',
    );
    final files = list.files ?? [];
    final entries = <DriveBackupEntry>[];
    for (final f in files) {
      final name = f.name ?? '';
      if (f.id == null || (!name.endsWith('.isar') && !name.endsWith('.isar.enc'))) {
        continue;
      }
      entries.add(
        DriveBackupEntry(
          id: f.id!,
          name: name,
          modifiedTime: f.modifiedTime ?? DateTime.fromMillisecondsSinceEpoch(0),
          sizeBytes: int.tryParse(f.size ?? ''),
          isEncrypted: name.endsWith('.enc'),
        ),
      );
    }
    entries.sort((a, b) => b.modifiedTime.compareTo(a.modifiedTime));
    return entries;
  }

  /// Public method for UI to list available backups for the primary Google account.
  Future<List<DriveBackupEntry>> listBackups() async {
    final accounts = await _authManager.getLinkedAccounts();
    final primary = accounts.firstWhere(
      (element) => element.isPrimary,
      orElse: () => throw StateError('No primary backup account configured.'),
    );
    final client = await _authManager.getHttpClient(primary, GoogleAuthManager.primaryScopes);
    if (client == null) {
      throw StateError('Could not authenticate. Please re-link your Google account.');
    }
    final driveApi = drive.DriveApi(client);
    return _listBackupFiles(driveApi);
  }

  // Startup cloud sync pull check
  Future<bool> syncOnStartup(DatabaseService dbService) async {
    try {

      final accounts = await _authManager.getLinkedAccounts();
      final primary = accounts.firstWhere(
        (element) => element.isPrimary,
        orElse: () => throw StateError('No primary backup account linked.'),
      );

      final client = await _authManager.getHttpClient(primary, GoogleAuthManager.primaryScopes);
      if (client == null) return false;

      final driveApi = drive.DriveApi(client);
      final backups = await _listBackupFiles(driveApi);
      if (backups.isEmpty) return false;
      final newest = backups.first;
      final cloudModifiedTime = newest.modifiedTime;

      final localLastBackupStr = await _storage.read(
        key: 'last_local_backup_time',
      );
      final localLastBackup = localLastBackupStr != null
          ? DateTime.parse(localLastBackupStr)
          : DateTime.fromMillisecondsSinceEpoch(0);

      // If the cloud backup is newer than our last local backup/sync by more than 10 seconds
      if (cloudModifiedTime.toUtc().isAfter(
        localLastBackup.toUtc().add(const Duration(seconds: 10)),
      )) {
        debugPrint(
          'Newer backup found on Google Drive ($cloudModifiedTime). Auto-restoring...',
        );
        final error = await restoreFromCloud(dbService);
        if (error == null) {
          await _storage.write(
            key: 'last_local_backup_time',
            value: cloudModifiedTime.toUtc().toIso8601String(),
          );
          return true;
        }
      }
      return false;
    } catch (e) {
      debugPrint('Startup cloud sync check: $e');
      return false;
    }
  }

  // Backup Isar DB to Google Drive AppData folder
  Future<String?> backupToCloud(DatabaseService dbService) async {
    try {
      final accounts = await _authManager.getLinkedAccounts();
      final primary = accounts.firstWhere(
        (element) => element.isPrimary,
        orElse: () => throw StateError('No primary backup account configured.'),
      );

      final client = await _authManager.getHttpClient(primary, GoogleAuthManager.primaryScopes);
      if (client == null) {
        return 'Could not authenticate. Please re-link your Google account.';
      }

      final driveApi = drive.DriveApi(client);

      // Get DB directory & copy DB bytes
      final dir = await getApplicationSupportDirectory();
      final isarDbFile = File(
        Platform.isWindows
            ? '${dir.path}\\default.isar'
            : '${dir.path}/default.isar',
      );

      if (!await isarDbFile.exists()) return 'Local database file not found.';
      final bytes = await isarDbFile.readAsBytes();

      // Create a new timestamped backup so previous backups are preserved
      final timestamp = DateTime.now().toUtc().millisecondsSinceEpoch;
      final media = drive.Media(Stream.value(bytes), bytes.length);
      final driveFile = drive.File()
        ..name = 'money_tracker_backup_$timestamp.isar'
        ..parents = ['appDataFolder'];

      await driveApi.files.create(driveFile, uploadMedia: media);

      // Keep only the most recent backups
      final allBackups = await _listBackupFiles(driveApi);
      for (final oldBackup in allBackups.skip(maxBackupsToKeep)) {
        try {
          await driveApi.files.delete(oldBackup.id);
        } catch (e) {
          debugPrint('Failed to prune old backup ${oldBackup.name}: $e');
        }
      }

      // Backup API keys and UI/AI preferences securely to appDataFolder
      final geminiKey = await _storage.read(key: 'ai_gemini_key') ?? '';
      final openaiKey = await _storage.read(key: 'ai_openai_key') ?? '';
      final ollamaHost = await _storage.read(key: 'ai_ollama_host') ?? '';
      final localDbKey = await _storage.read(key: 'local_db_encryption_key') ?? '';

      final prefs = await SharedPreferences.getInstance();
      final categoriesExpense = prefs.getStringList('categories_expense');
      final categoriesIncome = prefs.getStringList('categories_income');
      final categoriesTransfer = prefs.getStringList('categories_transfer');
      final customCategoryIcons = prefs.getStringList('custom_category_icons');
      final customCategoryColors = prefs.getStringList(
        'custom_category_colors',
      );
      final selectedModelId = prefs.getString('selectedModelId');
      final hasSeenModelOnboarding = prefs.getBool('hasSeenModelOnboarding');

      final keysMap = {
        'ai_gemini_key': geminiKey,
        'ai_openai_key': openaiKey,
        'ai_ollama_host': ollamaHost,
        'local_db_encryption_key': localDbKey,
        if (categoriesExpense != null) 'categories_expense': categoriesExpense,
        if (categoriesIncome != null) 'categories_income': categoriesIncome,
        if (categoriesTransfer != null)
          'categories_transfer': categoriesTransfer,
        if (customCategoryIcons != null)
          'custom_category_icons': customCategoryIcons,
        if (customCategoryColors != null)
          'custom_category_colors': customCategoryColors,
        if (selectedModelId != null) 'selectedModelId': selectedModelId,
        if (hasSeenModelOnboarding != null)
          'hasSeenModelOnboarding': hasSeenModelOnboarding,
      };
      
      final keysBytes = utf8.encode(jsonEncode(keysMap));
      final keysMedia = drive.Media(Stream.value(keysBytes), keysBytes.length);
      final keysFile = drive.File()
        ..name = 'money_tracker_keys.json'
        ..parents = ['appDataFolder'];

      final keysList = await driveApi.files.list(
        q: "name = 'money_tracker_keys.json' and parents in 'appDataFolder'",
        spaces: 'appDataFolder',
      );
      if (keysList.files != null && keysList.files!.isNotEmpty) {
        await driveApi.files.update(
          drive.File(),
          keysList.files!.first.id!,
          uploadMedia: keysMedia,
        );
      } else {
        await driveApi.files.create(keysFile, uploadMedia: keysMedia);
      }

      // Save last local backup/sync timestamp
      await _storage.write(
        key: 'last_local_backup_time',
        value: DateTime.now().toUtc().toIso8601String(),
      );

      return null;
    } catch (e) {
      debugPrint('Error backing up database to Google Drive: $e');
      return e.toString();
    }
  }

  // Restore/Sync Isar DB from Google Drive AppData folder
  Future<String?> restoreFromCloud(
    DatabaseService dbService, {
    String? fileId,
    bool? isEncrypted,
  }) async {
    try {
      final masterPassword = await _storage.read(key: 'sync_master_password') ?? '';

      final accounts = await _authManager.getLinkedAccounts();
      final primary = accounts.firstWhere(
        (element) => element.isPrimary,
        orElse: () => throw StateError('No primary backup account configured.'),
      );

      final client = await _authManager.getHttpClient(primary, GoogleAuthManager.primaryScopes);
      if (client == null) {
        return 'Could not authenticate. Please re-link your Google account.';
      }

      final driveApi = drive.DriveApi(client);

      final String targetFileId;
      final bool targetEncrypted;
      if (fileId != null) {
        targetFileId = fileId;
        targetEncrypted = isEncrypted ?? false;
      } else {
        final backups = await _listBackupFiles(driveApi);
        if (backups.isEmpty) {
          return 'No backup file found on Google Drive AppData folder.';
        }
        targetFileId = backups.first.id;
        targetEncrypted = backups.first.isEncrypted;
      }

      // Download bytes
      final drive.Media response =
          await driveApi.files.get(
                targetFileId,
                downloadOptions: drive.DownloadOptions.fullMedia,
              )
              as drive.Media;

      final List<int> dataBytes = [];
      await response.stream.forEach((element) => dataBytes.addAll(element));

      // Decrypt database bytes if encrypted
      final Uint8List decryptedBytes;
      if (targetEncrypted) {
        decryptedBytes = EncryptionHelper.decryptData(Uint8List.fromList(dataBytes), masterPassword);
      } else {
        decryptedBytes = Uint8List.fromList(dataBytes);
      }

      // Close database, write files, re-initialize
      await dbService.close();
      final dir = await getApplicationSupportDirectory();
      final isarDbFile = File(
        Platform.isWindows
            ? '${dir.path}\\default.isar'
            : '${dir.path}/default.isar',
      );

      await isarDbFile.writeAsBytes(decryptedBytes);
      await dbService.init();

      // Restore API keys if available
      var keysList = await driveApi.files.list(
        q: "name = 'money_tracker_keys.json' and parents in 'appDataFolder'",
        spaces: 'appDataFolder',
        $fields: 'files(id, name)',
      );
      bool isKeysEncrypted = false;
      if (keysList.files == null || keysList.files!.isEmpty) {
        keysList = await driveApi.files.list(
          q: "name = 'money_tracker_keys.json.enc' and parents in 'appDataFolder'",
          spaces: 'appDataFolder',
          $fields: 'files(id, name)',
        );
        isKeysEncrypted = true;
      }
      if (keysList.files != null && keysList.files!.isNotEmpty) {
        final keysResponse =
            await driveApi.files.get(
                  keysList.files!.first.id!,
                  downloadOptions: drive.DownloadOptions.fullMedia,
                )
                as drive.Media;
        final List<int> keysData = [];
        await keysResponse.stream.forEach(
          (element) => keysData.addAll(element),
        );
        if (keysData.isNotEmpty) {
          try {
            // Decrypt keys map if encrypted
            final Map<String, dynamic> keysMap;
            if (isKeysEncrypted) {
              final decryptedKeysBytes = EncryptionHelper.decryptData(Uint8List.fromList(keysData), masterPassword);
              keysMap = jsonDecode(utf8.decode(decryptedKeysBytes));
            } else {
              keysMap = jsonDecode(utf8.decode(keysData));
            }
            if ((keysMap['ai_gemini_key'] as String?)?.isNotEmpty == true) {
              await _storage.write(
                key: 'ai_gemini_key',
                value: keysMap['ai_gemini_key'],
              );
            }
            if ((keysMap['ai_openai_key'] as String?)?.isNotEmpty == true) {
              await _storage.write(
                key: 'ai_openai_key',
                value: keysMap['ai_openai_key'],
              );
            }
            if ((keysMap['ai_ollama_host'] as String?)?.isNotEmpty == true) {
              await _storage.write(
                key: 'ai_ollama_host',
                value: keysMap['ai_ollama_host'],
              );
            }
            if (keysMap['local_db_encryption_key'] != null) {
              await _storage.write(
                key: 'local_db_encryption_key',
                value: keysMap['local_db_encryption_key'],
              );
            }

            final prefs = await SharedPreferences.getInstance();
            if (keysMap['categories_expense'] != null) {
              await prefs.setStringList(
                'categories_expense',
                List<String>.from(keysMap['categories_expense'] as List),
              );
            }
            if (keysMap['categories_income'] != null) {
              await prefs.setStringList(
                'categories_income',
                List<String>.from(keysMap['categories_income'] as List),
              );
            }
            if (keysMap['categories_transfer'] != null) {
              await prefs.setStringList(
                'categories_transfer',
                List<String>.from(keysMap['categories_transfer'] as List),
              );
            }
            if (keysMap['custom_category_icons'] != null) {
              await prefs.setStringList(
                'custom_category_icons',
                List<String>.from(keysMap['custom_category_icons'] as List),
              );
            }
            if (keysMap['custom_category_colors'] != null) {
              await prefs.setStringList(
                'custom_category_colors',
                List<String>.from(keysMap['custom_category_colors'] as List),
              );
            }
            if (keysMap['selectedModelId'] != null) {
              await prefs.setString(
                'selectedModelId',
                keysMap['selectedModelId'] as String,
              );
            }
            if (keysMap['hasSeenModelOnboarding'] != null) {
              await prefs.setBool(
                'hasSeenModelOnboarding',
                keysMap['hasSeenModelOnboarding'] as bool,
              );
            }
            
            // Re-initialize Isar again if local keys changed (so database loads correct encryption keys)
            await dbService.close();
            await dbService.init();
          } catch (e) {
            debugPrint('Failed to decode restored keys: $e');
          }
        }
      }

      // Align local sync timestamp with restore time
      await _storage.write(
        key: 'last_local_backup_time',
        value: DateTime.now().toUtc().toIso8601String(),
      );

      return null;
    } catch (e) {
      debugPrint('Error restoring database from Google Drive: $e');
      return e.toString();
    }
  }
}
