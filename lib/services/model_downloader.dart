import 'dart:io';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:disk_space_2/disk_space_2.dart';
import '../services/model_repository.dart';

/// ---------------------------------------------------------
/// 🔑 PASTE YOUR HUGGING FACE TOKEN HERE FOR QUICK TESTING
/// ---------------------------------------------------------
const String kHardcodedHuggingFaceToken = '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';


class CancelToken {
  bool isCancelled = false;
  VoidCallback? onCancel;
  void cancel() {
    isCancelled = true;
    onCancel?.call();
  }
}

class DownloadStats {
  final int receivedBytes;
  final int totalBytes;
  final double speedBytesPerSec;

  const DownloadStats({
    this.receivedBytes = 0,
    this.totalBytes = 0,
    this.speedBytesPerSec = 0,
  });
}

/// Handles downloading and deletion of model files.
class ModelDownloader {
  ModelDownloader._();
  static final ModelDownloader instance = ModelDownloader._();

  /// Active downloads maps
  final Map<String, ValueNotifier<double>> activeDownloads = {};
  final Map<String, ValueNotifier<DownloadStats>> activeDownloadStats = {};
  final Map<String, CancelToken> activeCancelTokens = {};

  final FlutterLocalNotificationsPlugin _notifications = FlutterLocalNotificationsPlugin();
  bool _notificationsInitialized = false;

  Future<void> _ensureNotificationsInitialized() async {
    if (_notificationsInitialized) return;
    const androidInit = AndroidInitializationSettings('@mipmap/launcher_icon');
    await _notifications.initialize(const InitializationSettings(android: androidInit));
    final androidPlugin = _notifications.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.requestNotificationsPermission();
    _notificationsInitialized = true;
  }

  Future<void> _showProgressNotification(
    int id,
    String title,
    String body, {
    int? progress,
    bool ongoing = true,
  }) async {
    if (!Platform.isAndroid) return;
    await _ensureNotificationsInitialized();
    final androidDetails = AndroidNotificationDetails(
      'model_downloads',
      'Model Downloads',
      channelDescription: 'Shows progress for local LLM model downloads',
      importance: Importance.low,
      priority: Priority.low,
      onlyAlertOnce: true,
      ongoing: ongoing,
      showProgress: progress != null,
      maxProgress: 100,
      progress: progress ?? 0,
    );
    await _notifications.show(id, title, body, NotificationDetails(android: androidDetails));
  }

  /// Shows a consent dialog with free storage info before downloading.
  Future<bool> _showConsentDialog(BuildContext context, ModelMeta meta, int freeMb) async {
    return await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('Download Model'),
          content: Text(
            'Model: ${meta.displayName}\n'
            'Size: ${meta.sizeMb} MB\n'
            'Free space: $freeMb MB\n'
            '\nProceed with download?',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Cancel')),
            ElevatedButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Download')),
          ],
        );
      },
    ).then((value) => value ?? false);
  }

  /// Returns free internal storage in megabytes.
  Future<int> _getFreeStorageMb() async {
    try {
      final freeSpaceMb = await DiskSpace.getFreeDiskSpace;
      if (freeSpaceMb != null) {
        return freeSpaceMb.toInt();
      }
    } catch (e) {
      debugPrint('Failed to get disk space: $e');
    }
    return 8000; // Fallback
  }

  Future<int> _directorySize(Directory dir) async {
    int size = 0;
    await for (FileSystemEntity entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        size += await entity.length();
      }
    }
    return size;
  }

  /// Downloads the model file to the app's documents/models directory.
  /// Returns the local file path on success, null on failure or user cancellation.
  Future<String?> downloadModel(BuildContext context, ModelMeta meta, {Function(double)? onProgress, CancelToken? cancelToken}) async {
    final freeMb = await _getFreeStorageMb();
    if (freeMb < meta.sizeMb + 150) {
      // Not enough space – inform user.
      if (context.mounted) {
        await showDialog(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('Insufficient Storage'),
            content: Text('Not enough free space to download ${meta.displayName}.\nRequired: ${meta.sizeMb + 150} MB, Available: $freeMb MB.'),
            actions: [
              TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('OK')),
            ],
          ),
        );
      }
      return null;
    }

    final consent = await _showConsentDialog(context, meta, freeMb);
    if (!consent) return null;

    final progressNotifier = ValueNotifier<double>(0.0);
    final statsNotifier = ValueNotifier<DownloadStats>(
      DownloadStats(totalBytes: meta.sizeMb * 1024 * 1024),
    );
    final token = cancelToken ?? CancelToken();
    
    activeDownloads[meta.id] = progressNotifier;
    activeDownloadStats[meta.id] = statsNotifier;
    activeCancelTokens[meta.id] = token;

    final localPath = await ModelRepository.instance.localModelPath(meta.assetPath);
    final finalFile = File(localPath);
    final partFile = File('$localPath.part');
    final notifId = meta.id.hashCode & 0x7fffffff;

    try {
      await _showProgressNotification(
        notifId,
        'Downloading ${meta.displayName}',
        'Starting download...',
        progress: 0,
      );
      const storage = FlutterSecureStorage();
      String? hfToken = await storage.read(key: 'huggingface_token');
      if (hfToken == null || hfToken.isEmpty) {
        if (kHardcodedHuggingFaceToken != 'PASTE_YOUR_TOKEN_HERE' && kHardcodedHuggingFaceToken.isNotEmpty) {
          hfToken = kHardcodedHuggingFaceToken;
        }
      }

      const maxAttempts = 8;
      int? expectedTotalBytes;

      for (int attempt = 1; attempt <= maxAttempts; attempt++) {
        if (token.isCancelled) return null;

        final client = http.Client();
        IOSink? sink;
        StreamSubscription<List<int>>? subscription;
        Timer? idleTimer;
        final completer = Completer<void>();

        try {
          int existingBytes = await partFile.exists() ? await partFile.length() : 0;
          final request = http.Request('GET', Uri.parse(meta.officialUrl));
          if (hfToken != null && hfToken.isNotEmpty) {
            request.headers['Authorization'] = 'Bearer $hfToken';
          }
          if (existingBytes > 0) {
            request.headers['Range'] = 'bytes=$existingBytes-';
          }

          final response = await client.send(request).timeout(const Duration(seconds: 30));

          if (response.statusCode == 416 && expectedTotalBytes != null && existingBytes >= expectedTotalBytes) {
            // Already downloaded completely
            break;
          }
          if (response.statusCode != 200 && response.statusCode != 206) {
            throw Exception('Failed to download model: HTTP ${response.statusCode}');
          }

          final isResuming = response.statusCode == 206 && existingBytes > 0;
          if (!isResuming) {
            existingBytes = 0;
          }

          final contentLength = response.contentLength;
          if (contentLength != null) {
            expectedTotalBytes = existingBytes + contentLength;
          }
          final total = expectedTotalBytes ?? (meta.sizeMb * 1024 * 1024);

          sink = partFile.openWrite(mode: isResuming ? FileMode.append : FileMode.write);
          int received = existingBytes;
          int lastReported = received;
          var lastSampleTime = DateTime.now();
          int lastSampleBytes = received;

          void resetIdleTimer() {
            idleTimer?.cancel();
            idleTimer = Timer(const Duration(seconds: 30), () {
              if (!completer.isCompleted) {
                completer.completeError(TimeoutException('Download stalled for 30s'));
              }
            });
          }

          token.onCancel = () async {
            idleTimer?.cancel();
            await subscription?.cancel();
            try {
              await sink?.close();
            } catch (_) {}
            if (await partFile.exists()) {
              try {
                await partFile.delete();
              } catch (_) {}
            }
            if (!completer.isCompleted) {
              completer.complete();
            }
          };

          resetIdleTimer();
          subscription = response.stream.listen(
            (chunk) {
              if (token.isCancelled) {
                token.onCancel?.call();
                return;
              }
              resetIdleTimer();
              sink?.add(chunk);
              received += chunk.length;

              final now = DateTime.now();
              final elapsedMs = now.difference(lastSampleTime).inMilliseconds;
              if (elapsedMs >= 400) {
                final bytesDelta = received - lastSampleBytes;
                final speed = bytesDelta / (elapsedMs / 1000.0);
                statsNotifier.value = DownloadStats(
                  receivedBytes: received,
                  totalBytes: total,
                  speedBytesPerSec: speed,
                );
                lastSampleTime = now;
                lastSampleBytes = received;
              }

              final currentProgress = total > 0 ? (received / total).clamp(0.0, 1.0) : 0.0;
              if (total > 0 && (received - lastReported) / total >= 0.01) {
                progressNotifier.value = currentProgress;
                onProgress?.call(currentProgress);
                lastReported = received;

                final pct = (currentProgress * 100).round();
                final recMb = (received / (1024 * 1024)).toStringAsFixed(1);
                final totMb = (total / (1024 * 1024)).toStringAsFixed(1);
                _showProgressNotification(
                  notifId,
                  'Downloading ${meta.displayName}',
                  '$pct% ($recMb / $totMb MB)',
                  progress: pct,
                );
              }
            },
            onError: (e) {
              idleTimer?.cancel();
              if (!completer.isCompleted) {
                completer.completeError(e);
              }
            },
            onDone: () async {
              idleTimer?.cancel();
              try {
                await sink?.flush();
                await sink?.close();
                if (!completer.isCompleted) {
                  completer.complete();
                }
              } catch (e) {
                if (!completer.isCompleted) {
                  completer.completeError(e);
                }
              }
            },
            cancelOnError: true,
          );

          await completer.future;
          if (token.isCancelled) return null;

          final downloadedSize = await partFile.exists() ? await partFile.length() : 0;
          if (expectedTotalBytes != null && downloadedSize < expectedTotalBytes) {
            throw Exception('Incomplete download ($downloadedSize / $expectedTotalBytes bytes)');
          }

          // Download complete and verified
          break;
        } catch (e) {
          idleTimer?.cancel();
          await subscription?.cancel();
          try {
            await sink?.close();
          } catch (_) {}
          if (token.isCancelled) return null;
          if (attempt == maxAttempts || e.toString().contains('HTTP 401') || e.toString().contains('HTTP 403')) {
            rethrow;
          }
          await Future.delayed(const Duration(seconds: 2));
        } finally {
          client.close();
        }
      }

      if (token.isCancelled) return null;

      final finalSize = await partFile.exists() ? await partFile.length() : 0;
      if (expectedTotalBytes != null && finalSize < expectedTotalBytes) {
        throw Exception(
          'Download incomplete: ${(finalSize / (1024 * 1024)).toStringAsFixed(1)} MB of '
          '${(expectedTotalBytes / (1024 * 1024)).toStringAsFixed(1)} MB received.',
        );
      }

      if (await finalFile.exists()) {
        await finalFile.delete();
      }
      await partFile.rename(localPath);
      progressNotifier.value = 1.0;
      onProgress?.call(1.0);
      await _showProgressNotification(
        notifId,
        '${meta.displayName} Ready',
        'Model downloaded successfully.',
        ongoing: false,
      );
      return localPath;
    } catch (e) {
      if (token.isCancelled) {
        await _notifications.cancel(notifId);
        return null;
      }
      await _showProgressNotification(
        notifId,
        'Download Failed',
        '${meta.displayName} download did not complete.',
        ongoing: false,
      );
      // Show error dialog.
      if (context.mounted) {
        await showDialog(
          context: context,
          builder: (_) => AlertDialog(
            title: const Text('Download Failed'),
            content: Text('Error downloading ${meta.displayName}: $e'),
            actions: [
              TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('OK')),
            ],
          ),
        );
      }
      return null;
    } finally {
      activeDownloads.remove(meta.id);
      activeDownloadStats.remove(meta.id);
      activeCancelTokens.remove(meta.id);
    }
  }

  /// Deletes a downloaded model file.
  Future<bool> deleteModel(String id) async {
    final meta = await ModelRepository.instance.getMeta(id);
    if (meta == null) return false;
    final path = await ModelRepository.instance.localModelPath(meta.assetPath);
    final file = File(path);
    if (await file.exists()) {
      await file.delete();
      return true;
    }
    return false;
  }
}
