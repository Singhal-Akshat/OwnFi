import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:googleapis/gmail/v1.dart' as gmail;
import 'package:syncfusion_flutter_pdf/pdf.dart';
import '../../core/database_service.dart';
import '../../core/providers.dart';
import '../../core/sync/google_auth_manager.dart';
import '../../core/theme.dart';
import '../../features/expenses/models/transaction_model.dart';

class _GmailStatementAttachment {
  final String messageId;
  final String attachmentId;
  final String filename;
  final String subject;
  final DateTime date;
  final String? passwordHint;
  final LinkedGoogleAccount account;

  const _GmailStatementAttachment({
    required this.messageId,
    required this.attachmentId,
    required this.filename,
    required this.subject,
    required this.date,
    required this.account,
    this.passwordHint,
  });
}

class StatementLineItem {
  final DateTime date;
  final String description;
  final double amount;
  final bool isCredit;
  final Transaction? matchedTx;

  const StatementLineItem({
    required this.date,
    required this.description,
    required this.amount,
    required this.isCredit,
    this.matchedTx,
  });

  bool get isMatched => matchedTx != null;
}

class StatementImportPage extends ConsumerStatefulWidget {
  const StatementImportPage({super.key});

  @override
  ConsumerState<StatementImportPage> createState() =>
      _StatementImportPageState();
}

class _StatementImportPageState extends ConsumerState<StatementImportPage> {
  bool _isLoading = false;
  String? _fileName;
  String? _error;
  String? _rawExtractedText;
  List<StatementLineItem> _items = [];

  Future<List<String>> _getSavedPasswords() async {
    const storage = FlutterSecureStorage();
    final raw = await storage.read(key: 'pdf_passwords');
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .toList();
      }
    } catch (_) {}
    return [];
  }

  Future<void> _savePassword(String pwd) async {
    if (pwd.isEmpty) return;
    const storage = FlutterSecureStorage();
    final existing = await _getSavedPasswords();
    if (!existing.contains(pwd)) {
      existing.add(pwd);
      await storage.write(key: 'pdf_passwords', value: jsonEncode(existing));
    }
  }

  Future<String?> _askPasswordDialog({String? hint}) async {
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1A1F2E),
        title: const Text(
          'PDF Password Required',
          style: TextStyle(color: Colors.white),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (hint != null && hint.isNotEmpty) ...[
              Container(
                padding: const EdgeInsets.all(10),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: AppColors.neonTeal.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: AppColors.neonTeal.withValues(alpha: 0.3),
                  ),
                ),
                child: Text(
                  'Hint from email:\n$hint',
                  style: const TextStyle(
                    color: AppColors.neonTeal,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
            TextField(
              controller: ctrl,
              obscureText: true,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                labelText: 'Enter PDF Password (saved for next time)',
                labelStyle: TextStyle(color: Colors.white70),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.neonTeal,
            ),
            child: const Text(
              'Unlock & Save',
              style: TextStyle(color: Colors.black),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pickAndParsePdf() async {
    setState(() {
      _isLoading = true;
      _error = null;
      _items = [];
    });

    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf'],
      );
      if (result.isEmpty || result.single.path == null) {
        setState(() => _isLoading = false);
        return;
      }

      final file = File(result.single.path!);
      _fileName = result.single.name;
      final bytes = await file.readAsBytes();
      await _processPdfBytes(bytes);
    } catch (e) {
      setState(() {
        _error = 'Failed to read PDF: $e';
        _isLoading = false;
      });
    }
  }

  Future<void> _processPdfBytes(Uint8List bytes, {String? passwordHint}) async {
    PdfDocument? doc;
    try {
      doc = PdfDocument(inputBytes: bytes);
    } catch (_) {
      final passwords = await _getSavedPasswords();
      for (final pwd in passwords) {
        try {
          doc = PdfDocument(inputBytes: bytes, password: pwd);
          break;
        } catch (_) {}
      }
      if (doc == null && mounted) {
        final manualPwd = (await _askPasswordDialog(
          hint: passwordHint,
        ))?.trim();
        if (manualPwd != null && manualPwd.isNotEmpty) {
          doc = PdfDocument(inputBytes: bytes, password: manualPwd);
          await _savePassword(manualPwd);
        }
      }
    }

    if (doc == null) {
      setState(() {
        _error =
            'Could not unlock PDF. Check your password in Settings → Manage PDF Passwords.';
        _isLoading = false;
      });
      return;
    }

    final extractor = PdfTextExtractor(doc);
    final text = extractor.extractText();
    doc.dispose();

    final parsed = _parseStatementLines(text);
    final existingTxs = ref.read(transactionsProvider).valueOrNull ?? [];

    final reconciled = parsed.map((item) {
      Transaction? match;
      for (final tx in existingTxs) {
        if (tx.isDeleted) continue;
        final sameAmt = (tx.amount - item.amount).abs() <= 1.0;
        final daysDiff = tx.timestamp.difference(item.date).inDays.abs();
        if (sameAmt && daysDiff <= 3) {
          match = tx;
          break;
        }
      }
      return StatementLineItem(
        date: item.date,
        description: item.description,
        amount: item.amount,
        isCredit: item.isCredit,
        matchedTx: match,
      );
    }).toList();

    setState(() {
      _rawExtractedText = text;
      _items = reconciled;
      _isLoading = false;
    });
  }

  String? _extractPasswordHint(gmail.Message msg) {
    final plainBuf = StringBuffer();
    final htmlBuf = StringBuffer();
    void collect(gmail.MessagePart? part) {
      if (part == null) return;
      if (part.mimeType == 'text/plain' && part.body?.data != null) {
        try {
          plainBuf.writeln(utf8.decode(base64Url.decode(part.body!.data!)));
        } catch (_) {}
      } else if (part.mimeType == 'text/html' && part.body?.data != null) {
        try {
          htmlBuf.writeln(utf8.decode(base64Url.decode(part.body!.data!)));
        } catch (_) {}
      }
      for (final p in part.parts ?? []) {
        collect(p);
      }
    }

    collect(msg.payload);

    var text = plainBuf.toString().trim();
    if (text.isEmpty && htmlBuf.isNotEmpty) {
      text = htmlBuf
          .toString()
          .replaceAll(
            RegExp(
              r'<style[^>]*>.*?</style>',
              dotAll: true,
              caseSensitive: false,
            ),
            ' ',
          )
          .replaceAll(
            RegExp(r'<br\s*/?>|</p>|</div>|</tr>|</li>', caseSensitive: false),
            '\n',
          )
          .replaceAll(RegExp(r'<[^>]+>'), ' ')
          .replaceAll('&nbsp;', ' ')
          .replaceAll('&amp;', '&');
    }
    if (text.isEmpty) return null;

    final matches = <String>[];
    for (final rawLine in text.split(RegExp(r'\r?\n'))) {
      final line = rawLine.replaceAll(RegExp(r'\s+'), ' ').trim();
      final lower = line.toLowerCase();
      if (line.length > 12 &&
          line.length < 240 &&
          (lower.contains('password') ||
              lower.contains('ddmmyyyy') ||
              lower.contains('first 4') ||
              lower.contains('last 4') ||
              lower.contains('date of birth') ||
              lower.contains('dob') ||
              lower.contains('combination'))) {
        matches.add(line);
        if (matches.length >= 2) break;
      }
    }
    return matches.isEmpty ? null : matches.join('\n');
  }

  Future<void> _fetchFromGmail() async {
    setState(() {
      _isLoading = true;
      _error = null;
      _items = [];
    });

    try {
      final auth = ref.read(googleAuthManagerProvider);
      final accounts = await auth.getLinkedAccounts();
      if (accounts.isEmpty) {
        setState(() {
          _error = 'No Google account linked. Link one in Settings first.';
          _isLoading = false;
        });
        return;
      }

      final found = <_GmailStatementAttachment>[];
      final seenKeys = <String>{};
      for (final acc in accounts) {
        final client = await auth.getHttpClient(acc, [
          gmail.GmailApi.gmailReadonlyScope,
        ]);
        if (client == null) continue;
        final gmailApi = gmail.GmailApi(client);
        final list = await gmailApi.users.messages.list(
          'me',
          q: 'has:attachment filename:pdf (statement OR "credit card" OR "bank")',
          maxResults: 15,
        );
        for (final m in list.messages ?? []) {
          if (m.id == null) continue;
          final full = await gmailApi.users.messages.get('me', m.id!);
          final subject =
              full.payload?.headers
                  ?.firstWhere(
                    (h) => h.name?.toLowerCase() == 'subject',
                    orElse: () => gmail.MessagePartHeader(),
                  )
                  .value ??
              'Statement';
          final internalMs =
              int.tryParse(full.internalDate ?? '') ??
              DateTime.now().millisecondsSinceEpoch;
          final date = DateTime.fromMillisecondsSinceEpoch(internalMs);
          final hint = _extractPasswordHint(full);

          void findPdfParts(gmail.MessagePart? part) {
            if (part == null) return;
            final fname = part.filename ?? '';
            if (fname.toLowerCase().endsWith('.pdf') &&
                part.body?.attachmentId != null) {
              if (seenKeys.add('${m.id}|$fname')) {
                found.add(
                  _GmailStatementAttachment(
                    messageId: m.id!,
                    attachmentId: part.body!.attachmentId!,
                    filename: fname,
                    subject: subject,
                    date: date,
                    account: acc,
                    passwordHint: hint,
                  ),
                );
              }
            }
            for (final p in part.parts ?? []) {
              findPdfParts(p);
            }
          }

          findPdfParts(full.payload);
        }
      }

      if (!mounted) return;
      if (found.isEmpty) {
        setState(() {
          _error =
              'No PDF statement attachments found in linked Gmail accounts.';
          _isLoading = false;
        });
        return;
      }

      found.sort((a, b) => b.date.compareTo(a.date));
      const monthNames = [
        'Jan',
        'Feb',
        'Mar',
        'Apr',
        'May',
        'Jun',
        'Jul',
        'Aug',
        'Sep',
        'Oct',
        'Nov',
        'Dec',
      ];
      final monthKeys = <String>[];
      for (final att in found) {
        final key = '${monthNames[att.date.month - 1]} ${att.date.year}';
        if (!monthKeys.contains(key)) monthKeys.add(key);
      }
      String selectedMonth = 'All';

      final picked = await showDialog<_GmailStatementAttachment>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) {
            final filtered = selectedMonth == 'All'
                ? found
                : found
                      .where(
                        (att) =>
                            '${monthNames[att.date.month - 1]} ${att.date.year}' ==
                            selectedMonth,
                      )
                      .toList();
            return AlertDialog(
              backgroundColor: const Color(0xFF1A1F2E),
              title: const Text(
                'Select Statement from Gmail',
                style: TextStyle(color: Colors.white),
              ),
              content: SizedBox(
                width: double.maxFinite,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: ['All', ...monthKeys].map((mKey) {
                          final isSelected = selectedMonth == mKey;
                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(
                                mKey,
                                style: TextStyle(
                                  color: isSelected
                                      ? Colors.black
                                      : Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                              selected: isSelected,
                              selectedColor: AppColors.neonTeal,
                              backgroundColor: Colors.white10,
                              onSelected: (_) =>
                                  setDialogState(() => selectedMonth = mKey),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: filtered.length,
                        separatorBuilder: (_, __) =>
                            const Divider(color: Colors.white12),
                        itemBuilder: (_, i) {
                          final att = filtered[i];
                          final d = att.date;
                          final dateStr =
                              '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
                          return ListTile(
                            leading: const Icon(
                              Icons.picture_as_pdf_rounded,
                              color: AppColors.neonTeal,
                            ),
                            title: Text(
                              att.subject,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              '$dateStr • ${att.filename}',
                              style: const TextStyle(
                                color: Colors.white60,
                                fontSize: 11,
                              ),
                            ),
                            onTap: () => Navigator.of(ctx).pop(att),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Cancel'),
                ),
              ],
            );
          },
        ),
      );

      if (picked == null) {
        setState(() => _isLoading = false);
        return;
      }

      _fileName = picked.filename;
      final client = await auth.getHttpClient(picked.account, [
        gmail.GmailApi.gmailReadonlyScope,
      ]);
      if (client == null) {
        setState(() {
          _error = 'Could not authenticate Gmail client.';
          _isLoading = false;
        });
        return;
      }
      final gmailApi = gmail.GmailApi(client);
      final attachment = await gmailApi.users.messages.attachments.get(
        'me',
        picked.messageId,
        picked.attachmentId,
      );
      final bytes = Uint8List.fromList(base64Url.decode(attachment.data!));
      await _processPdfBytes(bytes, passwordHint: picked.passwordHint);
    } catch (e) {
      setState(() {
        _error = 'Failed to fetch from Gmail: $e';
        _isLoading = false;
      });
    }
  }

  List<StatementLineItem> _parseStatementLines(String text) {
    final results = <StatementLineItem>[];
    final lines = text
        .split(RegExp(r'\r?\n'))
        .map((e) => e.replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((e) => e.isNotEmpty)
        .toList();

    const datePattern = r'(\d{1,2}[/-]\d{1,2}[/-]\d{2,4}|\d{1,2}[\s-][A-Za-z]{3}[\s-]\d{2,4})';
    final sameLineRegex = RegExp(
      '^$datePattern(?:\\s+\\d{1,2}:\\d{2}(?::\\d{2})?)?\\s+(.+?)\\s+(?:₹|Rs\\.?\\s*)?([\\d,]+\\.\\d{2})\\s*(CR|DR|Cr|Dr|C|D)?(?:\\s+[\\d,]+\\.\\d{2})?\$',
    );
    final dateStartRegex = RegExp('^$datePattern(?:\\s+(.*))?\$');
    final amtOnlyRegex = RegExp(r'^(?:₹|Rs\.?\s*)?([\d,]+\.\d{2})\s*(CR|DR|Cr|Dr|C|D)?$');

    bool isSummaryLine(String desc) {
      final lower = desc.toLowerCase();
      return lower.contains('credit limit') ||
          lower.contains('cash limit') ||
          lower.contains('available limit') ||
          lower.contains('opening balance') ||
          lower.contains('closing balance') ||
          lower.contains('total amount due') ||
          lower.contains('minimum amount due') ||
          lower.contains('statement date') ||
          lower.contains('payment due date');
    }

    bool detectCredit(String desc, String crDr) {
      if (crDr == 'CR' || crDr == 'C') return true;
      final lower = desc.toLowerCase();
      return lower.contains('payment received') ||
          lower.contains('bbps') ||
          lower.contains('refund') ||
          lower.contains('reversal') ||
          lower.contains('cashback');
    }

    for (int i = 0; i < lines.length; i++) {
      final line = lines[i];
      final m = sameLineRegex.firstMatch(line);
      if (m != null) {
        final date = _tryParseDate(m.group(1)!);
        final desc = m.group(2)!.trim();
        final amount = double.tryParse(m.group(3)!.replaceAll(',', ''));
        final crDr = (m.group(4) ?? '').toUpperCase();
        if (date != null && amount != null && amount > 0 && desc.isNotEmpty && !isSummaryLine(desc)) {
          results.add(StatementLineItem(
            date: date,
            description: desc,
            amount: amount,
            isCredit: detectCredit(desc, crDr),
          ));
        }
        continue;
      }

      // Multi-line fallback: date on one line, description/amount on next 1-3 lines
      final dm = dateStartRegex.firstMatch(line);
      if (dm != null) {
        final date = _tryParseDate(dm.group(1)!);
        if (date == null) continue;
        final descParts = <String>[];
        if ((dm.group(2) ?? '').trim().isNotEmpty) {
          descParts.add(dm.group(2)!.trim());
        }
        for (int j = 1; j <= 3 && i + j < lines.length; j++) {
          final nextLine = lines[i + j];
          if (dateStartRegex.hasMatch(nextLine)) break;
          final am = amtOnlyRegex.firstMatch(nextLine);
          if (am != null) {
            final amount = double.tryParse(am.group(1)!.replaceAll(',', ''));
            final crDr = (am.group(2) ?? '').toUpperCase();
            final desc = descParts.join(' ').trim();
            if (amount != null && amount > 0 && desc.isNotEmpty && !isSummaryLine(desc)) {
              results.add(StatementLineItem(
                date: date,
                description: desc,
                amount: amount,
                isCredit: detectCredit(desc, crDr),
              ));
              i += j;
            }
            break;
          } else {
            descParts.add(nextLine);
          }
        }
      }
    }
    return results;
  }

  DateTime? _tryParseDate(String s) {
    const months = {
      'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
      'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
    };
    final parts = s.split(RegExp(r'[/\s-]+'));
    if (parts.length != 3) return null;
    final d = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]) ?? months[parts[1].toLowerCase()];
    var y = int.tryParse(parts[2]);
    if (d == null || m == null || y == null) return null;
    if (y < 100) y += 2000;
    return DateTime(y, m, d);
  }

  Future<void> _importMissing(List<StatementLineItem> missing) async {
    final db = ref.read(databaseServiceProvider);
    for (final item in missing) {
      final tx = Transaction()
        ..amount = item.amount
        ..description = item.description
        ..category = item.isCredit ? 'Income' : 'Shopping'
        ..transactionType = item.isCredit ? 'income' : 'expense'
        ..accountName = 'Credit Card'
        ..timestamp = item.date
        ..source = 'pdf_statement';
      await db.saveTransaction(tx);
    }
    ref.read(transactionsProvider.notifier).loadTransactions();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Imported ${missing.length} missing transactions!'),
          backgroundColor: AppColors.neonEmerald,
        ),
      );
    }
    // Re-run reconciliation in-memory
    setState(() {
      _items = _items
          .map(
            (e) => StatementLineItem(
              date: e.date,
              description: e.description,
              amount: e.amount,
              isCredit: e.isCredit,
              matchedTx: e.matchedTx ?? Transaction(),
            ),
          )
          .toList();
    });
  }

  @override
  Widget build(BuildContext context) {
    final matchedCount = _items.where((e) => e.isMatched).length;
    final missingItems = _items.where((e) => !e.isMatched).toList();

    return Scaffold(
      backgroundColor: const Color(0xFF0A0E17),
      appBar: AppBar(
        title: const Text('Statement Import & Verify'),
        backgroundColor: Colors.transparent,
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: _isLoading ? null : _fetchFromGmail,
                    icon: const Icon(
                      Icons.email_outlined,
                      color: Colors.black,
                      size: 18,
                    ),
                    label: Text(
                      _isLoading ? 'Working...' : 'Fetch from Gmail',
                      style: const TextStyle(
                        color: Colors.black,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.neonTeal,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _isLoading ? null : _pickAndParsePdf,
                    icon: const Icon(
                      Icons.upload_file_rounded,
                      color: AppColors.neonTeal,
                      size: 18,
                    ),
                    label: const Text(
                      'Upload PDF',
                      style: TextStyle(
                        color: AppColors.neonTeal,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (_fileName != null) ...[
              const SizedBox(height: 8),
              Text(
                'File: $_fileName',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: Colors.redAccent)),
            ],
            if (!_isLoading &&
                _error == null &&
                _rawExtractedText != null &&
                _items.isEmpty) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'PDF unlocked, but no standard transaction lines matched.',
                      style: TextStyle(
                        color: Colors.amber,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Extracted ${_rawExtractedText!.length} characters. Tap below to inspect the text format.',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () {
                        showDialog(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            backgroundColor: const Color(0xFF1A1F2E),
                            title: const Text(
                              'Extracted PDF Text',
                              style: TextStyle(color: Colors.white),
                            ),
                            content: SizedBox(
                              width: double.maxFinite,
                              height: 360,
                              child: SingleChildScrollView(
                                child: SelectableText(
                                  _rawExtractedText!,
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.of(ctx).pop(),
                                child: const Text('Close'),
                              ),
                            ],
                          ),
                        );
                      },
                      child: const Text(
                        'View Extracted Text',
                        style: TextStyle(color: AppColors.neonTeal),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (_items.isNotEmpty) ...[
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Verified: $matchedCount  •  Missing: ${missingItems.length}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (missingItems.isNotEmpty)
                    TextButton(
                      onPressed: () => _importMissing(missingItems),
                      child: const Text(
                        'Import All Missing',
                        style: TextStyle(color: AppColors.neonEmerald),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: ListView.separated(
                  itemCount: _items.length,
                  separatorBuilder: (_, __) =>
                      const Divider(color: Colors.white12),
                  itemBuilder: (_, i) {
                    final item = _items[i];
                    final d = item.date;
                    final dateStr =
                        '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
                    return ListTile(
                      leading: Icon(
                        item.isMatched
                            ? Icons.verified_rounded
                            : Icons.warning_amber_rounded,
                        color: item.isMatched
                            ? AppColors.neonEmerald
                            : Colors.amber,
                      ),
                      title: Text(
                        item.description,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                        ),
                      ),
                      subtitle: Text(
                        '$dateStr  •  ${item.isMatched ? 'Matched in app' : 'Not logged yet'}',
                        style: const TextStyle(
                          color: Colors.white60,
                          fontSize: 12,
                        ),
                      ),
                      trailing: Text(
                        '${item.isCredit ? '+' : '-'}₹${item.amount.toStringAsFixed(2)}',
                        style: TextStyle(
                          color: item.isCredit
                              ? AppColors.neonEmerald
                              : Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
