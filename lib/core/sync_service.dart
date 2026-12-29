import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'database_service.dart';
import 'utils/encryption_helper.dart';

class SyncService {
  final DatabaseService _dbService;
  final _storage = const FlutterSecureStorage();

  SyncService(this._dbService);

  // Encrypt database file using AES-256 CBC via EncryptionHelper
  Uint8List encryptDatabase(Uint8List rawBytes, String password) {
    return EncryptionHelper.encryptData(rawBytes, password);
  }

  // Decrypt database file
  Uint8List decryptDatabase(Uint8List encryptedBytes, String password) {
    return EncryptionHelper.decryptData(encryptedBytes, password);
  }

  // Get local database file
  Future<File> _getDatabaseFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/default.isar');
  }

  // Save sync credentials to secure storage
  Future<void> saveSyncConfig({
    required String masterPassword,
    required String webdavUrl,
    required String webdavUser,
    required String webdavPassword,
  }) async {
    await _storage.write(key: 'sync_master_password', value: masterPassword);
    await _storage.write(key: 'sync_webdav_url', value: webdavUrl);
    await _storage.write(key: 'sync_webdav_user', value: webdavUser);
    await _storage.write(key: 'sync_webdav_password', value: webdavPassword);
  }

  // Retrieve sync configuration
  Future<Map<String, String>> getSyncConfig() async {
    return {
      'masterPassword': await _storage.read(key: 'sync_master_password') ?? '',
      'webdavUrl': await _storage.read(key: 'sync_webdav_url') ?? '',
      'webdavUser': await _storage.read(key: 'sync_webdav_user') ?? '',
      'webdavPassword': await _storage.read(key: 'sync_webdav_password') ?? '',
    };
  }

  // Check if WebDAV is configured
  Future<bool> isConfigured() async {
    final config = await getSyncConfig();
    return config['masterPassword']!.isNotEmpty &&
        config['webdavUrl']!.isNotEmpty &&
        config['webdavUser']!.isNotEmpty;
  }

  // Upload encrypted backup to WebDAV
  Future<void> uploadBackup() async {
    final config = await getSyncConfig();
    if (config['masterPassword']!.isEmpty ||
        config['webdavUrl']!.isEmpty ||
        config['webdavUser']!.isEmpty) {
      throw Exception('Sync is not configured. Please save credentials first.');
    }

    final dbFile = await _getDatabaseFile();
    if (!await dbFile.exists()) {
      throw Exception('Local database file not found.');
    }

    // Read local db bytes
    final rawBytes = await dbFile.readAsBytes();

    // Encrypt
    final encryptedBytes = encryptDatabase(rawBytes, config['masterPassword']!);

    // Build URL & Auth header
    var urlStr = config['webdavUrl']!;
    if (!urlStr.endsWith('/')) urlStr += '/';
    final url = Uri.parse('${urlStr}default.isar.enc');

    final authBytes = utf8.encode(
      '${config['webdavUser']}:${config['webdavPassword']}',
    );
    final authHeader = 'Basic ${base64.encode(authBytes)}';

    // Upload database via PUT
    final response = await http
        .put(
          url,
          headers: {
            'Authorization': authHeader,
            'Content-Type': 'application/octet-stream',
          },
          body: encryptedBytes,
        )
        .timeout(const Duration(seconds: 25));

    if (response.statusCode != 200 &&
        response.statusCode != 201 &&
        response.statusCode != 204) {
      throw Exception(
        'WebDAV upload failed with status code ${response.statusCode}',
      );
    }

    // Gather and upload secure keys map
    try {
      final geminiKey = await _storage.read(key: 'ai_gemini_key') ?? '';
      final openaiKey = await _storage.read(key: 'ai_openai_key') ?? '';
      final ollamaHost = await _storage.read(key: 'ai_ollama_host') ?? '';
      final localDbKey = await _storage.read(key: 'local_db_encryption_key') ?? '';

      final prefs = await SharedPreferences.getInstance();
      final categoriesExpense = prefs.getStringList('categories_expense');
      final categoriesIncome = prefs.getStringList('categories_income');
      final categoriesTransfer = prefs.getStringList('categories_transfer');
      final customCategoryIcons = prefs.getStringList('custom_category_icons');
      final customCategoryColors = prefs.getStringList('custom_category_colors');
      final selectedModelId = prefs.getString('selectedModelId');
      final hasSeenModelOnboarding = prefs.getBool('hasSeenModelOnboarding');

      final keysMap = {
        'ai_gemini_key': geminiKey,
        'ai_openai_key': openaiKey,
        'ai_ollama_host': ollamaHost,
        'local_db_encryption_key': localDbKey,
        if (categoriesExpense != null) 'categories_expense': categoriesExpense,
        if (categoriesIncome != null) 'categories_income': categoriesIncome,
        if (categoriesTransfer != null) 'categories_transfer': categoriesTransfer,
        if (customCategoryIcons != null) 'custom_category_icons': customCategoryIcons,
        if (customCategoryColors != null) 'custom_category_colors': customCategoryColors,
        if (selectedModelId != null) 'selectedModelId': selectedModelId,
        if (hasSeenModelOnboarding != null) 'hasSeenModelOnboarding': hasSeenModelOnboarding,
      };

      final keysBytes = utf8.encode(jsonEncode(keysMap));
      final encryptedKeysBytes = EncryptionHelper.encryptData(
        Uint8List.fromList(keysBytes),
        config['masterPassword']!,
      );

      final keysUrl = Uri.parse('${urlStr}money_tracker_keys.json.enc');
      await http.put(
        keysUrl,
        headers: {
          'Authorization': authHeader,
          'Content-Type': 'application/octet-stream',
        },
        body: encryptedKeysBytes,
      ).timeout(const Duration(seconds: 25));
    } catch (e) {
      // Don't fail database upload if only keys upload failed, but log it
      print('Warning: WebDAV keys backup failed: $e');
    }
  }

  // Download and restore encrypted backup from WebDAV
  Future<void> restoreBackup() async {
    final config = await getSyncConfig();
    if (config['masterPassword']!.isEmpty ||
        config['webdavUrl']!.isEmpty ||
        config['webdavUser']!.isEmpty) {
      throw Exception('Sync is not configured. Please save credentials first.');
    }

    // Build URL & Auth header
    var urlStr = config['webdavUrl']!;
    if (!urlStr.endsWith('/')) urlStr += '/';
    final url = Uri.parse('${urlStr}default.isar.enc');

    final authBytes = utf8.encode(
      '${config['webdavUser']}:${config['webdavPassword']}',
    );
    final authHeader = 'Basic ${base64.encode(authBytes)}';

    // Download via GET
    final response = await http
        .get(url, headers: {'Authorization': authHeader})
        .timeout(const Duration(seconds: 25));

    if (response.statusCode != 200) {
      throw Exception(
        'Failed to download backup: WebDAV status ${response.statusCode}',
      );
    }

    final encryptedBytes = response.bodyBytes;
    if (encryptedBytes.length < 16) {
      throw Exception('Downloaded backup is corrupted or too small.');
    }

    // Decrypt
    final decryptedBytes = decryptDatabase(
      encryptedBytes,
      config['masterPassword']!,
    );

    // Write to local database file safely by closing Isar first
    final dbFile = await _getDatabaseFile();

    // Close current Isar session safely
    await _dbService.close();

    // Replace the database file on disk
    await dbFile.writeAsBytes(decryptedBytes, flush: true);

    // Re-initialize Isar database session
    await _dbService.init();

    // Download and restore secure keys map
    try {
      final keysUrl = Uri.parse('${urlStr}money_tracker_keys.json.enc');
      final keysResponse = await http
          .get(keysUrl, headers: {'Authorization': authHeader})
          .timeout(const Duration(seconds: 25));

      if (keysResponse.statusCode == 200 && keysResponse.bodyBytes.isNotEmpty) {
        final decryptedKeysBytes = EncryptionHelper.decryptData(
          keysResponse.bodyBytes,
          config['masterPassword']!,
        );
        final keysMap = jsonDecode(utf8.decode(decryptedKeysBytes)) as Map<String, dynamic>;

        if ((keysMap['ai_gemini_key'] as String?)?.isNotEmpty == true) {
          await _storage.write(key: 'ai_gemini_key', value: keysMap['ai_gemini_key']);
        }
        if ((keysMap['ai_openai_key'] as String?)?.isNotEmpty == true) {
          await _storage.write(key: 'ai_openai_key', value: keysMap['ai_openai_key']);
        }
        if ((keysMap['ai_ollama_host'] as String?)?.isNotEmpty == true) {
          await _storage.write(key: 'ai_ollama_host', value: keysMap['ai_ollama_host']);
        }
        if (keysMap['local_db_encryption_key'] != null) {
          await _storage.write(key: 'local_db_encryption_key', value: keysMap['local_db_encryption_key']);
        }

        final prefs = await SharedPreferences.getInstance();
        if (keysMap['categories_expense'] != null) {
          await prefs.setStringList('categories_expense', List<String>.from(keysMap['categories_expense'] as List));
        }
        if (keysMap['categories_income'] != null) {
          await prefs.setStringList('categories_income', List<String>.from(keysMap['categories_income'] as List));
        }
        if (keysMap['categories_transfer'] != null) {
          await prefs.setStringList('categories_transfer', List<String>.from(keysMap['categories_transfer'] as List));
        }
        if (keysMap['custom_category_icons'] != null) {
          await prefs.setStringList('custom_category_icons', List<String>.from(keysMap['custom_category_icons'] as List));
        }
        if (keysMap['custom_category_colors'] != null) {
          await prefs.setStringList('custom_category_colors', List<String>.from(keysMap['custom_category_colors'] as List));
        }
        if (keysMap['selectedModelId'] != null) {
          await prefs.setString('selectedModelId', keysMap['selectedModelId'] as String);
        }
        if (keysMap['hasSeenModelOnboarding'] != null) {
          await prefs.setBool('hasSeenModelOnboarding', keysMap['hasSeenModelOnboarding'] as bool);
        }
        
        // Re-initialize Isar again if local keys changed (so database loads correct encryption keys)
        await _dbService.close();
        await _dbService.init();
      }
    } catch (e) {
      print('Warning: Failed to restore keys during WebDAV restore: $e');
    }
  }
}
