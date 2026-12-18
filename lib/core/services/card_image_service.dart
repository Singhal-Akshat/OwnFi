import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

class RemoteCardAsset {
  final String name;
  final String file;
  final String? bank;

  const RemoteCardAsset({
    required this.name,
    required this.file,
    this.bank,
  });

  factory RemoteCardAsset.fromJson(Map<String, dynamic> json) {
    return RemoteCardAsset(
      name: (json['name'] ?? '').toString(),
      file: (json['file'] ?? '').toString(),
      bank: json['bank']?.toString(),
    );
  }
}

/// Fetches credit card images dynamically from GitHub/jsDelivr CDN and caches them locally.
class CardImageService {
  CardImageService._();
  static final CardImageService instance = CardImageService._();

  static const String baseCdnUrl =
      'https://cdn.jsdelivr.net/gh/Singhal-Akshat/OwnFi@main/assets/credit_card_images';

  Future<Directory> _cacheDir() async {
    final supportDir = await getApplicationSupportDirectory();
    final dir = Directory('${supportDir.path}/card_images');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  /// Fetches the remote cards.json manifest (falls back to cached manifest if offline).
  Future<List<RemoteCardAsset>> fetchCardCatalog() async {
    final dir = await _cacheDir();
    final manifestFile = File('${dir.path}/cards.json');

    try {
      final resp = await http
          .get(Uri.parse('$baseCdnUrl/cards.json'))
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode == 200) {
        await manifestFile.writeAsString(resp.body);
        return _parseManifest(resp.body);
      }
    } catch (e) {
      debugPrint('CardImageService: failed to fetch remote catalog: $e');
    }

    if (await manifestFile.exists()) {
      try {
        return _parseManifest(await manifestFile.readAsString());
      } catch (_) {}
    }
    return [];
  }

  List<RemoteCardAsset> _parseManifest(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! List) return [];
    return decoded
        .whereType<Map<String, dynamic>>()
        .map(RemoteCardAsset.fromJson)
        .where((e) => e.file.isNotEmpty)
        .toList();
  }

  /// Returns a locally cached image File, downloading it from CDN if not cached yet.
  Future<File?> getCardImageFile(String filename) async {
    if (filename.isEmpty) return null;
    final dir = await _cacheDir();
    final localFile = File('${dir.path}/$filename');
    if (await localFile.exists()) {
      return localFile;
    }

    try {
      final resp = await http
          .get(Uri.parse('$baseCdnUrl/$filename'))
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        await localFile.writeAsBytes(resp.bodyBytes);
        return localFile;
      }
    } catch (e) {
      debugPrint('CardImageService: failed to download $filename: $e');
    }
    return null;
  }
}
