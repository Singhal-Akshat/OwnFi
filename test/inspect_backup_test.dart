import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:googleapis/drive/v3.dart' as drive;
import 'package:googleapis_auth/auth_io.dart' as auth;
import 'package:http/http.dart' as http;
import 'package:isar/isar.dart';
import 'package:my_personal_tracker/features/expenses/models/transaction_model.dart';
import 'package:my_personal_tracker/features/expenses/models/budget_model.dart';
import 'package:my_personal_tracker/features/expenses/models/alert_model.dart';
import 'package:my_personal_tracker/features/expenses/models/subscription_model.dart';
import 'package:my_personal_tracker/features/cards_loans/models/card_loan_models.dart';
import 'package:my_personal_tracker/features/investments/models/holding_model.dart';

void main() {
  test('Download and Inspect Google Drive Backup', () async {
    final clientSecretFile = File('client_secret.json');
    expect(await clientSecretFile.exists(), true, reason: 'client_secret.json not found');

    final jsonContent = await clientSecretFile.readAsString();
    final config = jsonDecode(jsonContent);
    final oauthParams = config['installed'] ?? config['web'];
    expect(oauthParams, isNotNull, reason: 'Invalid client_secret.json format');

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
        q: "name = 'money_tracker_backup.isar' and parents in 'appDataFolder'",
        spaces: 'appDataFolder',
        $fields: 'files(id, name, modifiedTime, size)',
      );

      if (list.files == null || list.files!.isEmpty) {
        print('No money_tracker_backup.isar file found on Google Drive AppData.');
        return;
      }

      final file = list.files!.first;
      print('Downloading backup file: ${file.name} (Size: ${file.size}, Modified: ${file.modifiedTime})');

      final drive.Media response = await driveApi.files.get(
        file.id!,
        downloadOptions: drive.DownloadOptions.fullMedia,
      ) as drive.Media;

      final bytes = <int>[];
      await response.stream.forEach((element) => bytes.addAll(element));

      // Save to a temporary file
      final tempDir = Directory.systemTemp.createTempSync();
      final tempDbFile = File('${tempDir.path}/downloaded_backup.isar');
      await tempDbFile.writeAsBytes(bytes);
      print('Saved backup to temporary path: ${tempDbFile.path}');

      // Open the downloaded Isar database
      final isar = await Isar.open(
        [
          TransactionSchema,
          CreditCardSchema,
          LoanSchema,
          HoldingSchema,
          BankAccountSchema,
          BudgetSchema,
          InAppAlertSchema,
          SubscriptionSchema,
        ],
        directory: tempDir.path,
        name: 'downloaded_backup',
      );

      final transactionsCount = await isar.transactions.count();
      print('\n=========================================');
      print('Total Transactions in Backup: $transactionsCount');
      print('=========================================');

      final latestTransactions = await isar.transactions
          .where()
          .sortByTimestampDesc()
          .limit(15)
          .findAll();

      print('\n--- Latest 15 Transactions in Backup ---');
      for (var tx in latestTransactions) {
        print('Date: ${tx.timestamp.toIso8601String()} | Category: ${tx.category} | Description: ${tx.description} | Amount: ${tx.amount}');
      }
      print('----------------------------------------\n');

      await isar.close();
      tempDir.deleteSync(recursive: true);
    } catch (e) {
      print('Error inspecting backup: $e');
    } finally {
      client.close();
    }
  });
}
