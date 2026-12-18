import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:isar/isar.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:encrypt/encrypt.dart' as enc;
import '../features/expenses/models/transaction_model.dart';
import '../features/expenses/models/budget_model.dart';
import '../features/expenses/models/alert_model.dart';
import '../features/expenses/models/subscription_model.dart';
import '../features/cards_loans/models/card_loan_models.dart';
import '../features/investments/models/holding_model.dart';
import 'logging/structured_logger.dart';
import 'database/db_migration.dart';

part 'database_service.g.dart';

// Riverpod provider for the database service
@Riverpod(keepAlive: true)
DatabaseService databaseService(DatabaseServiceRef ref) {
  return DatabaseService();
}

class DatabaseService {
  Isar? _isar;
  VoidCallback? onChanged;
  static const _storage = FlutterSecureStorage();
  enc.Key? _localEncryptionKey;

  Isar get isar {
    if (_isar == null) {
      throw StateError(
        'DatabaseService has not been initialized. Call init() first.',
      );
    }
    return _isar!;
  }

  Future<void> _initLocalEncryptionKey() async {
    String? keyHex = await _storage.read(key: 'local_db_encryption_key');
    if (keyHex == null || keyHex.isEmpty) {
      final rand = Random.secure();
      final keyBytes = List.generate(32, (_) => rand.nextInt(256));
      keyHex = keyBytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      await _storage.write(key: 'local_db_encryption_key', value: keyHex);
    }
    
    final List<int> keyBytes = [];
    for (int i = 0; i < keyHex.length; i += 2) {
      keyBytes.add(int.parse(keyHex.substring(i, i + 2), radix: 16));
    }
    _localEncryptionKey = enc.Key(Uint8List.fromList(keyBytes));
  }

  String _encrypt(String plaintext) {
    if (plaintext.isEmpty || _localEncryptionKey == null) return plaintext;
    
    final rand = Random.secure();
    final ivBytes = Uint8List.fromList(List.generate(16, (_) => rand.nextInt(256)));
    final iv = enc.IV(ivBytes);
    
    final encrypter = enc.Encrypter(enc.AES(_localEncryptionKey!, mode: enc.AESMode.cbc));
    final encrypted = encrypter.encrypt(plaintext, iv: iv);
    
    return 'enc:${base64.encode(iv.bytes)}:${encrypted.base64}';
  }

  String _decrypt(String ciphertext) {
    if (ciphertext.isEmpty || _localEncryptionKey == null) return ciphertext;
    if (!ciphertext.startsWith('enc:')) return ciphertext; // Legacy plaintext fallback
    
    try {
      final parts = ciphertext.split(':');
      if (parts.length != 3) return ciphertext;
      
      final iv = enc.IV(base64.decode(parts[1]));
      final encryptedVal = enc.Encrypted.fromBase64(parts[2]);
      
      final encrypter = enc.Encrypter(enc.AES(_localEncryptionKey!, mode: enc.AESMode.cbc));
      return encrypter.decrypt(encryptedVal, iv: iv);
    } catch (e) {
      debugPrint('Local decryption failed: $e');
      return ciphertext; // Safe fallback
    }
  }

  Future<void> init() async {
    if (_isar != null) return;
    await _initLocalEncryptionKey();
    final dir = await getApplicationSupportDirectory();
    _isar = await Isar.open(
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
      directory: dir.path,
      inspector: true, // Enable local Isar DB inspector in debug mode
    );

    // Run database migrations
    final migrationManager = DbMigrationManager();
    await migrationManager.runMigrations(_isar!);

    await seedDemoData();
    await _fixLegacyLogoAssets();
  }

  Future<void> _fixLegacyLogoAssets() async {
    final banks = await isar.bankAccounts.where().findAll();
    bool needsUpdate = false;
    for (final bank in banks) {
      if (bank.logoAsset == 'SBI.svg') {
        bank.logoAsset = 'SBI-logo.svg';
        needsUpdate = true;
      }
    }
    if (needsUpdate) {
      await isar.writeTxn(() async {
        await isar.bankAccounts.putAll(banks);
      });
    }
  }

  Future<void> close() async {
    if (_isar != null) {
      await _isar!.close();
      _isar = null;
    }
  }

  Future<void> seedDemoData() async {
    const storage = FlutterSecureStorage();
    final hasCleared = await storage.read(key: 'settings_has_cleared_data');
    if (hasCleared == 'true') return; // do not re-seed if the user cleared data

    final cardCount = await isar.creditCards.count();
    if (cardCount > 0) return; // already seeded

    await isar.writeTxn(() async {
      // 1. Credit Cards
      final card1 = CreditCard()
        ..cardName = 'HDFC Regalia'
        ..last4 = '1234'
        ..creditLimit = 500000.0
        ..statementDay = 15
        ..dueDay = 5
        ..balance = 145000.0
        ..activeEmis = [
          CreditCardEmi()
            ..description = 'MacBook Pro 16'
            ..totalAmount = 240000.0
            ..monthlyInstallment = 20000.0
            ..totalMonths = 12
            ..remainingMonths = 8
            ..startDate = DateTime.now().subtract(const Duration(days: 120)),
        ];

      final card2 = CreditCard()
        ..cardName = 'ICICI Amazon Pay'
        ..last4 = '5678'
        ..creditLimit = 300000.0
        ..statementDay = 20
        ..dueDay = 10
        ..balance = 24500.0;

      await isar.creditCards.putAll([card1, card2]);

      // 2. Loans
      final loan1 = Loan()
        ..contactName = 'SBI Home Loan'
        ..isLent = false
        ..amount = 4500000.0
        ..interestRate = 8.5
        ..compoundInterval = 'monthly'
        ..startDate = DateTime.now().subtract(const Duration(days: 365))
        ..emiAmount = 38200.0
        ..remainingBalance = 4320000.0;

      final loan2 = Loan()
        ..contactName = 'Joy (Split settlement)'
        ..isLent = true
        ..amount = 3500.0
        ..interestRate = 0.0
        ..compoundInterval = 'none'
        ..startDate = DateTime.now().subtract(const Duration(days: 5))
        ..emiAmount = 0.0
        ..remainingBalance = 3500.0;

      await isar.loans.putAll([loan1, loan2]);

      // 3. Holdings
      final holding1 = Holding()
        ..symbol = 'TCS'
        ..name = 'Tata Consultancy Services'
        ..quantity = 25.0
        ..buyAvgPrice = 3820.0
        ..currentPrice = 4150.0
        ..assetType = 'stock'
        ..broker = 'zerodha';

      final holding2 = Holding()
        ..symbol = 'RELIANCE'
        ..name = 'Reliance Industries Ltd.'
        ..quantity = 50.0
        ..buyAvgPrice = 2450.0
        ..currentPrice = 2920.0
        ..assetType = 'stock'
        ..broker = 'zerodha';

      final holding3 = Holding()
        ..symbol = 'Parag Parikh Flexi Cap'
        ..name = 'Direct Growth Mutual Fund'
        ..quantity = 1240.0
        ..buyAvgPrice = 62.4
        ..currentPrice = 78.9
        ..assetType = 'mutual_fund'
        ..broker = 'coin';

      await isar.holdings.putAll([holding1, holding2, holding3]);

      // 4. Transactions
      final tx1 = Transaction()
        ..amount = 649.0
        ..description = 'Netflix Subscription'
        ..timestamp = DateTime.now().subtract(const Duration(days: 1))
        ..transactionType = 'expense'
        ..category = 'Entertainment'
        ..cardId = '1'
        ..accountName = 'Credit Card'
        ..source = 'demo';

      final tx2 = Transaction()
        ..amount = 1200.0
        ..description = 'Dinner at restaurant'
        ..timestamp = DateTime.now().subtract(const Duration(days: 2))
        ..transactionType = 'expense'
        ..category = 'Food'
        ..cardId = null
        ..accountName = 'Cash'
        ..source = 'demo';

      final tx3 = Transaction()
        ..amount = 75000.0
        ..description = 'Monthly Salary'
        ..timestamp = DateTime.now().subtract(const Duration(days: 5))
        ..transactionType = 'income'
        ..category = 'Salary'
        ..cardId = null
        ..accountName = 'bank:1'
        ..source = 'demo';

      await isar.transactions.putAll([tx1, tx2, tx3]);

      // 5. Bank Accounts
      final bank1 = BankAccount()
        ..bankName = 'HDFC Bank'
        ..accountHolderName = 'Akshat Singhal'
        ..last4 = '9876'
        ..fullAccountNumber = _encrypt('50100234567890')
        ..ifscCode = _encrypt('HDFC0000123')
        ..balance = 125430.0
        ..logoAsset = 'HDB.svg'
        ..colorHex = '#003366';

      final bank2 = BankAccount()
        ..bankName = 'State Bank of India'
        ..accountHolderName = 'Akshat Singhal'
        ..last4 = '4321'
        ..fullAccountNumber = _encrypt('30012345678')
        ..ifscCode = _encrypt('SBIN0000301')
        ..balance = 45320.0
        ..logoAsset = 'SBI-logo.svg'
        ..colorHex = '#2196F3';

      await isar.bankAccounts.putAll([bank1, bank2]);
    });
  }

  // ----------------- TRANSACTIONS CRUD -----------------
  List<Transaction> getActiveTransactionsSync() {
    return isar.transactions
        .filter()
        .isDeletedEqualTo(false)
        .sortByTimestampDesc()
        .findAllSync();
  }

  List<Transaction> getAllTransactionsSync() {
    return getActiveTransactionsSync();
  }

  Future<List<Transaction>> getActiveTransactions() async {
    return isar.transactions
        .filter()
        .isDeletedEqualTo(false)
        .sortByTimestampDesc()
        .findAll();
  }

  Future<List<Transaction>> getAllTransactions() async {
    return getActiveTransactions();
  }

  Future<List<Transaction>> getDeletedTransactions() async {
    return isar.transactions
        .filter()
        .isDeletedEqualTo(true)
        .sortByDeletedAtDesc()
        .findAll();
  }

  void _applyLoanAmount(Loan loan, double amount, String type) {
    if (type == 'income') {
      if (loan.isLent) {
        // We received money on a lent receivable: reduces remaining balance
        if (amount >= loan.remainingBalance) {
          final excess = amount - loan.remainingBalance;
          if (excess > 0) {
            loan.isLent = false; // Flips to borrowed (debt)
            loan.remainingBalance = excess;
            loan.amount = excess;
            loan.isCompleted = false;
          } else {
            loan.remainingBalance = 0.0;
            loan.isCompleted = true;
          }
        } else {
          loan.remainingBalance -= amount;
        }
      } else {
        // We received money on a borrowed debt: we borrowed more!
        loan.amount += amount;
        loan.remainingBalance += amount;
        loan.isCompleted = false;
      }
    } else if (type == 'expense' || type == 'transfer') {
      if (loan.isLent) {
        // We spent/transferred money on a lent receivable: we lent more!
        loan.amount += amount;
        loan.remainingBalance += amount;
        loan.isCompleted = false;
      } else {
        // We paid/repaid a borrowed debt: reduces remaining balance
        if (amount >= loan.remainingBalance) {
          final overpaid = amount - loan.remainingBalance;
          if (overpaid > 0) {
            loan.isLent = true; // Flips to receivable (lent)
            loan.remainingBalance = overpaid;
            loan.amount = overpaid;
            loan.isCompleted = false;
          } else {
            loan.remainingBalance = 0.0;
            loan.isCompleted = true;
          }
        } else {
          loan.remainingBalance -= amount;
        }
      }
    }
  }

  void _revertLoanAmount(Loan loan, double amount, String type) {
    if (type == 'income') {
      if (loan.isLent) {
        // Reverting repayment of a receivable: add it back
        loan.remainingBalance += amount;
        loan.isCompleted = false;
      } else {
        // Reverting borrowing more on a debt: subtract it
        loan.remainingBalance -= amount;
        loan.amount -= amount;
        if (loan.remainingBalance < 0) {
          // It flipped when borrowing!
          final excess = loan.remainingBalance.abs();
          loan.isLent = true;
          loan.remainingBalance = excess;
          loan.amount = excess;
        }
        loan.isCompleted = loan.remainingBalance <= 0;
      }
    } else if (type == 'expense' || type == 'transfer') {
      if (loan.isLent) {
        // Reverting lending more on a receivable: subtract it
        loan.remainingBalance -= amount;
        loan.amount -= amount;
        if (loan.remainingBalance < 0) {
          // It flipped when lending!
          final excess = loan.remainingBalance.abs();
          loan.isLent = false;
          loan.remainingBalance = excess;
          loan.amount = excess;
        }
        loan.isCompleted = loan.remainingBalance <= 0;
      } else {
        // Reverting repayment of a debt: add it back
        loan.remainingBalance += amount;
        loan.isCompleted = false;
      }
    }
  }

  void _applyLoanTransaction(Loan loan, Transaction transaction) {
    final amount = transaction.isSplit && transaction.splitDetails.isNotEmpty
        ? transaction.splitDetails.first.amount
        : transaction.amount;
    _applyLoanAmount(loan, amount, transaction.transactionType);
  }

  void _revertLoanTransaction(Loan loan, Transaction transaction) {
    final amount = transaction.isSplit && transaction.splitDetails.isNotEmpty
        ? transaction.splitDetails.first.amount
        : transaction.amount;
    _revertLoanAmount(loan, amount, transaction.transactionType);
  }

  Future<void> saveTransaction(Transaction transaction) async {
    await isar.writeTxn(() async {
      // Revert old transaction balances if we are updating an existing transaction
      if (transaction.id != null && transaction.id != Isar.autoIncrement) {
        final oldTx = await isar.transactions.get(transaction.id);
        if (oldTx != null && !oldTx.isDeleted) {
          if (oldTx.cardId != null) {
            if (oldTx.cardId!.startsWith('bank:')) {
              final toBankIdInt = int.tryParse(oldTx.cardId!.substring(5));
              if (toBankIdInt != null) {
                final toBank = await isar.bankAccounts.get(toBankIdInt);
                if (toBank != null) {
                  if (oldTx.transactionType == 'transfer') {
                    toBank.balance -= oldTx.amount;
                  }
                  await isar.bankAccounts.put(toBank);
                }
              }
            } else {
              final cardIdInt = int.tryParse(oldTx.cardId!);
              if (cardIdInt != null) {
                final card = await isar.creditCards.get(cardIdInt);
                if (card != null) {
                  if (oldTx.transactionType == 'expense') {
                    card.balance -= oldTx.amount;
                  } else if (oldTx.transactionType == 'transfer' || oldTx.transactionType == 'income') {
                    card.balance += oldTx.amount;
                  }
                  await isar.creditCards.put(card);
                }
              }
            }
          }

          if (oldTx.accountName != null &&
              oldTx.accountName!.startsWith('bank:')) {
            final bankIdInt = int.tryParse(oldTx.accountName!.substring(5));
            if (bankIdInt != null) {
              final bank = await isar.bankAccounts.get(bankIdInt);
              if (bank != null) {
                if (oldTx.transactionType == 'expense' ||
                    oldTx.transactionType == 'transfer') {
                  bank.balance += oldTx.amount;
                } else if (oldTx.transactionType == 'income') {
                  bank.balance -= oldTx.amount;
                }
                await isar.bankAccounts.put(bank);
              }
            }
          }

          // Revert old transaction's effect on loans
          // 1. Revert loans created by oldTx
          final createdLoans = await isar.loans.filter().linkedTransactionIdEqualTo(oldTx.id).findAll();
          for (final createdLoan in createdLoans) {
            // Is this friend still in the new splits?
            final newDetail = (transaction.isSplit && !transaction.isDeleted)
                ? transaction.splitDetails.firstWhere(
                    (d) => d.friendName?.trim().toLowerCase() == createdLoan.contactName.trim().toLowerCase(),
                    orElse: () => TransactionSplitDetail()..amount = -1.0)
                : (TransactionSplitDetail()..amount = -1.0);

            if (newDetail.amount >= 0) {
              // Friend still exists in new splits. Adjust the loan.
              final oldDetail = oldTx.isSplit
                  ? oldTx.splitDetails.firstWhere(
                      (d) => d.friendName?.trim().toLowerCase() == createdLoan.contactName.trim().toLowerCase(),
                      orElse: () => TransactionSplitDetail())
                  : TransactionSplitDetail();
              final double oldAmt = oldDetail.amount > 0 ? oldDetail.amount : oldTx.amount;
              final double newAmt = newDetail.amount;
              final double delta = newAmt - oldAmt;

              createdLoan.amount = newAmt;
              createdLoan.remainingBalance += delta;
              if (createdLoan.remainingBalance < 0) createdLoan.remainingBalance = 0;
              createdLoan.isCompleted = createdLoan.remainingBalance == 0;
              await isar.loans.put(createdLoan);
            } else {
              // Friend removed or split disabled. Delete or clear link.
              final otherLinks = await isar.transactions.filter().linkedLoanIdEqualTo(createdLoan.id).findAll();
              final otherLinksCount = otherLinks.where((tx) => tx.id != oldTx.id).length;
              if (otherLinksCount == 0) {
                await isar.loans.delete(createdLoan.id);
              } else {
                final oldDetail = oldTx.isSplit
                    ? oldTx.splitDetails.firstWhere(
                        (d) => d.friendName?.trim().toLowerCase() == createdLoan.contactName.trim().toLowerCase(),
                        orElse: () => TransactionSplitDetail())
                    : TransactionSplitDetail();
                final double oldAmt = oldDetail.amount > 0 ? oldDetail.amount : oldTx.amount;
                createdLoan.amount -= oldAmt;
                createdLoan.remainingBalance -= oldAmt;
                if (createdLoan.amount < 0) createdLoan.amount = 0;
                if (createdLoan.remainingBalance < 0) createdLoan.remainingBalance = 0;
                createdLoan.linkedTransactionId = null;
                createdLoan.isCompleted = createdLoan.remainingBalance == 0;
                await isar.loans.put(createdLoan);
              }
            }
          }

          // 2. Revert loans where oldTx was applied as a payment
          if (oldTx.isSplit) {
            for (final detail in oldTx.splitDetails) {
              if (detail.friendName != null && detail.friendName!.isNotEmpty) {
                final loans = await isar.loans.filter().contactNameEqualTo(detail.friendName!).findAll();
                for (final loan in loans) {
                  if (loan.linkedTransactionId != oldTx.id) {
                    _revertLoanAmount(loan, detail.amount, oldTx.transactionType);
                    await isar.loans.put(loan);
                  }
                }
              }
            }
          } else if (oldTx.linkedLoanId != null) {
            final oldLoan = await isar.loans.get(oldTx.linkedLoanId!);
            if (oldLoan != null && oldLoan.linkedTransactionId != oldTx.id) {
              _revertLoanAmount(oldLoan, oldTx.amount, oldTx.transactionType);
              await isar.loans.put(oldLoan);
            }
          }
        }
      }

      await isar.transactions.put(transaction);

      // Adjust credit card balance if transaction is linked to a card
      if (transaction.cardId != null && !transaction.isDeleted) {
        if (transaction.cardId!.startsWith('bank:')) {
          final toBankIdInt = int.tryParse(transaction.cardId!.substring(5));
          if (toBankIdInt != null) {
            final toBank = await isar.bankAccounts.get(toBankIdInt);
            if (toBank != null) {
              if (transaction.transactionType == 'transfer') {
                toBank.balance += transaction.amount;
              }
              await isar.bankAccounts.put(toBank);
            }
          }
        } else {
          final cardIdInt = int.tryParse(transaction.cardId!);
          if (cardIdInt != null) {
            final card = await isar.creditCards.get(cardIdInt);
            if (card != null) {
              if (transaction.transactionType == 'expense') {
                card.balance += transaction.amount;
              } else if (transaction.transactionType == 'transfer' || transaction.transactionType == 'income') {
                card.balance -= transaction.amount;
              }
              await isar.creditCards.put(card);
            }
          }
        }
      }

      // Adjust bank account balance if transaction is linked to a bank
      if (transaction.accountName != null &&
          transaction.accountName!.startsWith('bank:') &&
          !transaction.isDeleted) {
        final bankIdInt = int.tryParse(transaction.accountName!.substring(5));
        if (bankIdInt != null) {
          final bank = await isar.bankAccounts.get(bankIdInt);
          if (bank != null) {
            if (transaction.transactionType == 'expense' ||
                transaction.transactionType == 'transfer') {
              bank.balance -= transaction.amount;
            } else if (transaction.transactionType == 'income') {
              bank.balance += transaction.amount;
            }
            await isar.bankAccounts.put(bank);
          }
        }
      }

      // Adjust/Apply to linked loan
      if (!transaction.isDeleted) {
        if (transaction.isSplit) {
          for (final detail in transaction.splitDetails) {
            if (detail.friendName != null && detail.friendName!.isNotEmpty) {
              // Does this transaction already have a created loan for this friend?
              var loan = await isar.loans
                  .filter()
                  .linkedTransactionIdEqualTo(transaction.id)
                  .contactNameEqualTo(detail.friendName!)
                  .findFirst();

              if (loan != null) {
                // Bidirectional link is set
                if (loan.linkedTransactionId != transaction.id) {
                  loan.linkedTransactionId = transaction.id;
                  await isar.loans.put(loan);
                }
              } else {
                // Is there an active loan we should apply to?
                final activeLoan = await isar.loans
                    .filter()
                    .contactNameEqualTo(detail.friendName!)
                    .isCompletedEqualTo(false)
                    .findFirst();

                if (activeLoan != null && activeLoan.linkedTransactionId != transaction.id) {
                  _applyLoanAmount(activeLoan, detail.amount, transaction.transactionType);
                  await isar.loans.put(activeLoan);
                } else {
                  // Create new loan
                  final newLoan = Loan()
                    ..contactName = detail.friendName!
                    ..isLent = true
                    ..amount = detail.amount
                    ..remainingBalance = detail.amount
                    ..startDate = transaction.timestamp
                    ..interestRate = 0.0
                    ..compoundInterval = 'none'
                    ..emiAmount = 0.0
                    ..isCompleted = false
                    ..linkedTransactionId = transaction.id;
                  await isar.loans.put(newLoan);
                }
              }
            }
          }
        } else if (transaction.linkedLoanId != null) {
          final loan = await isar.loans.get(transaction.linkedLoanId!);
          if (loan != null) {
            if (loan.linkedTransactionId == -1) {
              // It was newly created by this transaction. Assign the bidirectional link!
              loan.linkedTransactionId = transaction.id;
              await isar.loans.put(loan);
            } else if (loan.linkedTransactionId != transaction.id) {
              // It is an existing loan, and this transaction is a payment towards it.
              // Apply the new payment transaction!
              _applyLoanAmount(loan, transaction.amount, transaction.transactionType);
              await isar.loans.put(loan);
            }
          }
        }
      }
    });
    onChanged?.call();
  }

  Future<void> softDeleteTransaction(int id) async {
    print('DEBUG: softDeleteTransaction called for id: $id');
    Transaction? deletedTx;
    await isar.writeTxn(() async {
      final transaction = await isar.transactions.get(id);
      if (transaction != null) {
        transaction.isDeleted = true;
        transaction.deletedAt = DateTime.now();
        deletedTx = transaction;

        // 1. Delete loans created by this transaction
        final createdLoans = await isar.loans.filter().linkedTransactionIdEqualTo(id).findAll();
        for (final loan in createdLoans) {
          await isar.loans.delete(loan.id);
          print('DEBUG: softDeleteTransaction - deleted loan ID ${loan.id} created by transaction ID $id');
        }

        // 2. Revert loans where this transaction was applied as a payment/repayment
        if (transaction.isSplit) {
          for (final detail in transaction.splitDetails) {
            if (detail.friendName != null && detail.friendName!.isNotEmpty) {
              final loans = await isar.loans.filter().contactNameEqualTo(detail.friendName!).findAll();
              for (final loan in loans) {
                if (loan.linkedTransactionId != transaction.id) {
                  _revertLoanAmount(loan, detail.amount, transaction.transactionType);
                  await isar.loans.put(loan);
                  print('DEBUG: softDeleteTransaction - reverted split portion payment of ${detail.amount} from loan ID ${loan.id}');
                }
              }
            }
          }
        } else if (transaction.linkedLoanId != null) {
          final loan = await isar.loans.get(transaction.linkedLoanId!);
          if (loan != null && loan.linkedTransactionId != id) {
            _revertLoanAmount(loan, transaction.amount, transaction.transactionType);
            await isar.loans.put(loan);
            print('DEBUG: softDeleteTransaction - reverted payment of ${transaction.amount} from loan ID ${transaction.linkedLoanId}');
          }
        }

        await isar.transactions.put(transaction);
        print(
          'DEBUG: softDeleteTransaction - marked transaction ${transaction.id} as deleted. type: ${transaction.transactionType}, amount: ${transaction.amount}, accountName: ${transaction.accountName}, cardId: ${transaction.cardId}',
        );

        if (transaction.cardId != null) {
          if (transaction.cardId!.startsWith('bank:')) {
            final toBankIdInt = int.tryParse(transaction.cardId!.substring(5));
            if (toBankIdInt != null) {
              final toBank = await isar.bankAccounts.get(toBankIdInt);
              if (toBank != null) {
                final oldBalance = toBank.balance;
                if (transaction.transactionType == 'transfer') {
                  toBank.balance -= transaction.amount;
                }
                await isar.bankAccounts.put(toBank);
                print(
                  'DEBUG: softDeleteTransaction - reverted cardId bank (toBank) balance from $oldBalance to ${toBank.balance}',
                );
              }
            }
          } else {
            // Revert card balance adjustment
            final cardIdInt = int.tryParse(transaction.cardId!);
            if (cardIdInt != null) {
              final card = await isar.creditCards.get(cardIdInt);
              if (card != null) {
                final oldBalance = card.balance;
                if (transaction.transactionType == 'expense') {
                  card.balance -= transaction.amount;
                } else if (transaction.transactionType == 'transfer') {
                  card.balance += transaction.amount;
                }
                await isar.creditCards.put(card);
                print(
                  'DEBUG: softDeleteTransaction - reverted creditCard balance from $oldBalance to ${card.balance}',
                );
              }
            }
          }
        }

        if (transaction.accountName != null &&
            transaction.accountName!.startsWith('bank:')) {
          // Revert bank balance adjustment
          final bankIdInt = int.tryParse(transaction.accountName!.substring(5));
          if (bankIdInt != null) {
            final bank = await isar.bankAccounts.get(bankIdInt);
            if (bank != null) {
              final oldBalance = bank.balance;
              if (transaction.transactionType == 'expense' ||
                  transaction.transactionType == 'transfer') {
                bank.balance += transaction.amount;
              } else if (transaction.transactionType == 'income') {
                bank.balance -= transaction.amount;
              }
              await isar.bankAccounts.put(bank);
              print(
                'DEBUG: softDeleteTransaction - reverted accountName bank balance from $oldBalance to ${bank.balance}',
              );
            } else {
              print(
                'DEBUG: softDeleteTransaction - bank account with id $bankIdInt not found in DB',
              );
            }
          }
        }
      } else {
        print(
          'DEBUG: softDeleteTransaction - transaction with id $id was null',
        );
      }
    });

    if (deletedTx != null) {
      print(
        'DEBUG: softDeleteTransaction - deletedTx source: ${deletedTx!.source}, timestamp: ${deletedTx!.timestamp}',
      );
      if (deletedTx!.source == 'sms' || deletedTx!.source == 'sms_email') {
        try {
          const storage = FlutterSecureStorage();
          final lastSyncStr = await storage.read(key: 'last_sms_sync_time');
          print(
            'DEBUG: softDeleteTransaction - current last_sms_sync_time: $lastSyncStr',
          );
          if (lastSyncStr != null) {
            final lastSync = DateTime.parse(lastSyncStr);
            if (deletedTx!.timestamp.isBefore(lastSync)) {
              final targetTime = deletedTx!.timestamp.subtract(
                const Duration(seconds: 1),
              );
              await storage.write(
                key: 'last_sms_sync_time',
                value: targetTime.toIso8601String(),
              );
              print(
                'DEBUG: softDeleteTransaction - successfully moved last_sms_sync_time back to $targetTime',
              );
            } else {
              print(
                'DEBUG: softDeleteTransaction - transaction timestamp is not before last sync time',
              );
            }
          }
        } catch (e) {
          print(
            'DEBUG: softDeleteTransaction - failed to update last_sms_sync_time: $e',
          );
        }
      }
    }

    onChanged?.call();
  }

  Future<void> deleteTransaction(int id) async {
    await softDeleteTransaction(id);
  }

  Future<void> restoreTransaction(int id) async {
    await isar.writeTxn(() async {
      final transaction = await isar.transactions.get(id);
      if (transaction != null) {
        transaction.isDeleted = false;
        transaction.deletedAt = null;
        await isar.transactions.put(transaction);

        if (transaction.cardId != null) {
          if (transaction.cardId!.startsWith('bank:')) {
            final toBankIdInt = int.tryParse(transaction.cardId!.substring(5));
            if (toBankIdInt != null) {
              final toBank = await isar.bankAccounts.get(toBankIdInt);
              if (toBank != null) {
                if (transaction.transactionType == 'transfer') {
                  toBank.balance += transaction.amount;
                }
                await isar.bankAccounts.put(toBank);
              }
            }
          } else {
            // Re-apply card balance adjustment
            final cardIdInt = int.tryParse(transaction.cardId!);
            if (cardIdInt != null) {
              final card = await isar.creditCards.get(cardIdInt);
              if (card != null) {
                if (transaction.transactionType == 'expense') {
                  card.balance += transaction.amount;
                } else if (transaction.transactionType == 'transfer') {
                  card.balance -= transaction.amount;
                }
                await isar.creditCards.put(card);
              }
            }
          }
        }

        if (transaction.accountName != null &&
            transaction.accountName!.startsWith('bank:')) {
          // Re-apply bank balance adjustment
          final bankIdInt = int.tryParse(transaction.accountName!.substring(5));
          if (bankIdInt != null) {
            final bank = await isar.bankAccounts.get(bankIdInt);
            if (bank != null) {
              if (transaction.transactionType == 'expense' ||
                  transaction.transactionType == 'transfer') {
                bank.balance -= transaction.amount;
              } else if (transaction.transactionType == 'income') {
                bank.balance += transaction.amount;
              }
              await isar.bankAccounts.put(bank);
            }
          }
        }

        // Restore linked loan
        if (transaction.isSplit) {
          for (final detail in transaction.splitDetails) {
            if (detail.friendName != null && detail.friendName!.isNotEmpty) {
              final activeLoan = await isar.loans
                  .filter()
                  .contactNameEqualTo(detail.friendName!)
                  .isCompletedEqualTo(false)
                  .findFirst();

              if (activeLoan != null && activeLoan.linkedTransactionId != transaction.id) {
                _applyLoanAmount(activeLoan, detail.amount, transaction.transactionType);
                await isar.loans.put(activeLoan);
                print('DEBUG: restoreTransaction - re-applied payment of ${detail.amount} to active loan ID: ${activeLoan.id}');
              } else {
                final loan = Loan()
                  ..contactName = detail.friendName!
                  ..isLent = true
                  ..amount = detail.amount
                  ..remainingBalance = detail.amount
                  ..startDate = transaction.timestamp
                  ..linkedTransactionId = transaction.id
                  ..isCompleted = false;
                await isar.loans.put(loan);
                print('DEBUG: restoreTransaction - recreated split loan for ${detail.friendName}');
              }
            }
          }
        } else if (transaction.linkedLoanId != null) {
          var loan = await isar.loans.get(transaction.linkedLoanId!);
          if (loan == null) {
            // Recreate the loan since it was deleted when the transaction was deleted!
            loan = Loan()
              ..id = transaction.linkedLoanId! // preserve the old ID so other repayments can link back to it!
              ..contactName = transaction.description
              ..isLent = (transaction.transactionType == 'expense' || transaction.transactionType == 'transfer')
              ..amount = transaction.amount
              ..remainingBalance = transaction.amount
              ..startDate = transaction.timestamp
              ..linkedTransactionId = transaction.id
              ..isCompleted = false;
            
            await isar.loans.put(loan);
            print('DEBUG: restoreTransaction - recreated deleted loan ID: ${transaction.linkedLoanId} from creator transaction');
          } else {
            // It is an existing loan (this transaction was just a payment/repayment), so re-apply the payment
            _applyLoanTransaction(loan, transaction);
            await isar.loans.put(loan);
            print('DEBUG: restoreTransaction - re-applied payment to loan ID: ${transaction.linkedLoanId}');
          }
        }
      }
    });
    onChanged?.call();
  }

  Future<void> permanentlyDeleteTransaction(int id) async {
    await isar.writeTxn(() async {
      final transaction = await isar.transactions.get(id);
      if (transaction != null) {
        if (transaction.linkedLoanId != null) {
          final loan = await isar.loans.get(transaction.linkedLoanId!);
          if (loan != null) {
            if (loan.linkedTransactionId == id) {
              await isar.loans.delete(loan.id);
            }
          }
        }
        final linkedLoans = await isar.loans
            .filter()
            .linkedTransactionIdEqualTo(id)
            .findAll();
        for (final loan in linkedLoans) {
          await isar.loans.delete(loan.id);
        }
      }
      await isar.transactions.delete(id);
    });
    onChanged?.call();
  }

  Future<void> clearAllTransactions() async {
    await isar.writeTxn(() async {
      await isar.transactions.clear();

      // Reset card balances to 0.0 when clearing all transactions
      final cards = await isar.creditCards.where().findAll();
      for (var card in cards) {
        card.balance = 0.0;
        await isar.creditCards.put(card);
      }

      // Reset bank account balances to 0.0 when clearing all transactions
      final banks = await isar.bankAccounts.where().findAll();
      for (var bank in banks) {
        bank.balance = 0.0;
        await isar.bankAccounts.put(bank);
      }
    });
    onChanged?.call();
  }

  Future<void> clearAllLoans() async {
    await isar.writeTxn(() async {
      await isar.loans.clear();
    });
    onChanged?.call();
  }

  // ----------------- CREDIT CARDS CRUD -----------------
  List<CreditCard> getAllCreditCardsSync() {
    final cards = isar.creditCards.where().findAllSync();
    for (var card in cards) {
      card.fullCardNumber = _decrypt(card.fullCardNumber);
      card.expiryDate = _decrypt(card.expiryDate);
      card.cvv = _decrypt(card.cvv);
    }
    return cards;
  }

  Future<List<CreditCard>> getAllCreditCards() async {
    final cards = await isar.creditCards.where().findAll();
    for (var card in cards) {
      card.fullCardNumber = _decrypt(card.fullCardNumber);
      card.expiryDate = _decrypt(card.expiryDate);
      card.cvv = _decrypt(card.cvv);
    }
    return cards;
  }

  Future<void> saveCreditCard(CreditCard card) async {
    await isar.writeTxn(() async {
      final encryptedCard = CreditCard()
        ..id = card.id
        ..cardName = card.cardName
        ..last4 = card.last4
        ..creditLimit = card.creditLimit
        ..statementDay = card.statementDay
        ..dueDay = card.dueDay
        ..balance = card.balance
        ..fullCardNumber = _encrypt(card.fullCardNumber)
        ..expiryDate = _encrypt(card.expiryDate)
        ..cvv = _encrypt(card.cvv)
        ..brand = card.brand
        ..imageUrl = card.imageUrl
        ..currentSpendings = card.currentSpendings
        ..statementAmount = card.statementAmount
        ..activeEmis = card.activeEmis;
        
      await isar.creditCards.put(encryptedCard);
    });
    onChanged?.call();
  }

  Future<void> deleteCreditCard(int id) async {
    await isar.writeTxn(() async {
      await isar.creditCards.delete(id);
    });
    onChanged?.call();
  }

  // ----------------- LOANS CRUD -----------------
  List<Loan> getAllLoansSync() {
    return isar.loans.where().findAllSync();
  }

  Future<List<Loan>> getAllLoans() async {
    return isar.loans.where().findAll();
  }

  Future<int> saveLoan(Loan loan) async {
    final id = await isar.writeTxn(() async {
      return await isar.loans.put(loan);
    });
    onChanged?.call();
    return id;
  }

  Future<void> deleteLoan(int id) async {
    await isar.writeTxn(() async {
      final linkedTxs = await isar.transactions
          .filter()
          .linkedLoanIdEqualTo(id)
          .findAll();
      for (final tx in linkedTxs) {
        tx.linkedLoanId = null;
        await isar.transactions.put(tx);
      }
      await isar.loans.delete(id);
    });
    onChanged?.call();
  }

  // ----------------- HOLDINGS CRUD -----------------
  List<Holding> getAllHoldingsSync() {
    return isar.holdings.where().findAllSync();
  }

  Future<List<Holding>> getAllHoldings() async {
    return isar.holdings.where().findAll();
  }

  Future<void> saveHolding(Holding holding) async {
    await isar.writeTxn(() async {
      await isar.holdings.put(holding);
    });
    onChanged?.call();
  }

  Future<void> deleteHolding(int id) async {
    await isar.writeTxn(() async {
      await isar.holdings.delete(id);
    });
    onChanged?.call();
  }

  Future<void> clearHoldings() async {
    await isar.writeTxn(() async {
      await isar.holdings.clear();
    });
    onChanged?.call();
  }

  // ----------------- BANK ACCOUNTS CRUD -----------------
  List<BankAccount> getAllBankAccountsSync() {
    final accounts = isar.bankAccounts.where().findAllSync();
    for (var acc in accounts) {
      acc.fullAccountNumber = _decrypt(acc.fullAccountNumber);
      acc.ifscCode = _decrypt(acc.ifscCode);
    }
    return accounts;
  }

  Future<List<BankAccount>> getAllBankAccounts() async {
    final accounts = await isar.bankAccounts.where().findAll();
    for (var acc in accounts) {
      acc.fullAccountNumber = _decrypt(acc.fullAccountNumber);
      acc.ifscCode = _decrypt(acc.ifscCode);
    }
    return accounts;
  }

  Future<void> saveBankAccount(BankAccount account) async {
    await isar.writeTxn(() async {
      final encryptedAccount = BankAccount()
        ..id = account.id
        ..bankName = account.bankName
        ..accountHolderName = account.accountHolderName
        ..last4 = account.last4
        ..fullAccountNumber = _encrypt(account.fullAccountNumber)
        ..ifscCode = _encrypt(account.ifscCode)
        ..balance = account.balance
        ..logoAsset = account.logoAsset
        ..colorHex = account.colorHex;

      await isar.bankAccounts.put(encryptedAccount);
    });
    onChanged?.call();
  }

  Future<void> deleteBankAccount(int id) async {
    await isar.writeTxn(() async {
      await isar.bankAccounts.delete(id);
    });
    onChanged?.call();
  }

  Future<void> clearAllData() async {
    const storage = FlutterSecureStorage();
    await storage.write(key: 'settings_has_cleared_data', value: 'true');

    await isar.writeTxn(() async {
      await isar.transactions.clear();
      await isar.creditCards.clear();
      await isar.loans.clear();
      await isar.holdings.clear();
      await isar.bankAccounts.clear();
      await isar.budgets.clear();
      await isar.inAppAlerts.clear();
      await isar.subscriptions.clear();
    });
    onChanged?.call();
  }

  // ----------------- SUBSCRIPTIONS CRUD -----------------
  Future<List<Subscription>> getSubscriptions() async {
    return isar.subscriptions.where().findAll();
  }

  List<Subscription> getSubscriptionsSync() {
    return isar.subscriptions.where().findAllSync();
  }

  Future<void> saveSubscription(Subscription sub) async {
    await isar.writeTxn(() async {
      await isar.subscriptions.put(sub);
    });
    onChanged?.call();
  }

  Future<void> deleteSubscription(int id) async {
    await isar.writeTxn(() async {
      await isar.subscriptions.delete(id);
    });
    onChanged?.call();
  }

  // ----------------- BUDGETS CRUD -----------------
  Future<List<Budget>> getMonthlyBudgets(int yearMonth) async {
    return isar.budgets.filter().yearMonthEqualTo(yearMonth).findAll();
  }

  List<Budget> getMonthlyBudgetsSync(int yearMonth) {
    return isar.budgets.filter().yearMonthEqualTo(yearMonth).findAllSync();
  }

  Future<void> saveBudget(Budget budget) async {
    await isar.writeTxn(() async {
      await isar.budgets.put(budget);
    });
    onChanged?.call();
  }

  Future<void> deleteBudget(int id) async {
    await isar.writeTxn(() async {
      await isar.budgets.delete(id);
    });
    onChanged?.call();
  }

  // ----------------- ALERTS CRUD -----------------
  Future<List<InAppAlert>> getUnreadAlerts() async {
    return isar.inAppAlerts.filter().isReadEqualTo(false).sortByTimestampDesc().findAll();
  }

  List<InAppAlert> getUnreadAlertsSync() {
    return isar.inAppAlerts.filter().isReadEqualTo(false).sortByTimestampDesc().findAllSync();
  }

  Future<void> saveAlert(InAppAlert alert) async {
    await isar.writeTxn(() async {
      await isar.inAppAlerts.put(alert);
    });
    onChanged?.call();
  }

  Future<void> markAlertAsRead(int id) async {
    await isar.writeTxn(() async {
      final alert = await isar.inAppAlerts.get(id);
      if (alert != null) {
        alert.isRead = true;
        await isar.inAppAlerts.put(alert);
      }
    });
    onChanged?.call();
  }
}
