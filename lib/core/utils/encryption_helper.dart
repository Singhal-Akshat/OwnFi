import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as enc;

class EncryptionHelper {
  /// Derive a 256-bit AES key from a password and salt using PBKDF2 (HMAC-SHA256, 10,000 iterations)
  static Uint8List deriveKey(String password, List<int> salt) {
    final hmac = Hmac(sha256, utf8.encode(password));
    const keyLength = 32; // 256 bits
    const iterations = 10000;
    final key = Uint8List(keyLength);
    final block = Uint8List(salt.length + 4);
    block.setRange(0, salt.length, salt);

    int offset = 0;
    int blockIndex = 1;

    while (offset < keyLength) {
      // Set blockIndex in big endian format
      block[block.length - 4] = (blockIndex >> 24) & 0xff;
      block[block.length - 3] = (blockIndex >> 16) & 0xff;
      block[block.length - 2] = (blockIndex >> 8) & 0xff;
      block[block.length - 1] = blockIndex & 0xff;

      var u = hmac.convert(block).bytes;
      final f = Uint8List.fromList(u);

      for (int i = 1; i < iterations; i++) {
        u = hmac.convert(u).bytes;
        for (int j = 0; j < f.length; j++) {
          f[j] ^= u[j];
        }
      }

      final chunkLength = (keyLength - offset) < f.length ? (keyLength - offset) : f.length;
      key.setRange(offset, offset + chunkLength, f);
      offset += chunkLength;
      blockIndex++;
    }

    return key;
  }

  /// Encrypt payload using AES-256 CBC.
  /// Prepends [16 bytes Salt] + [16 bytes IV] to the ciphertext.
  static Uint8List encryptData(Uint8List rawBytes, String password) {
    final rand = Random.secure();
    final salt = Uint8List.fromList(List.generate(16, (_) => rand.nextInt(256)));
    final ivBytes = Uint8List.fromList(List.generate(16, (_) => rand.nextInt(256)));
    
    final keyBytes = deriveKey(password, salt);
    final iv = enc.IV(ivBytes);

    final encrypter = enc.Encrypter(
      enc.AES(enc.Key(keyBytes), mode: enc.AESMode.cbc),
    );
    final encrypted = encrypter.encryptBytes(rawBytes, iv: iv);

    // Combined package: [16 bytes Salt] + [16 bytes IV] + [Ciphertext]
    final result = Uint8List(salt.length + iv.bytes.length + encrypted.bytes.length);
    result.setRange(0, salt.length, salt);
    result.setRange(salt.length, salt.length + iv.bytes.length, iv.bytes);
    result.setRange(salt.length + iv.bytes.length, result.length, encrypted.bytes);
    
    return result;
  }

  /// Decrypt a combined payload encrypted with encryptData
  static Uint8List decryptData(Uint8List encryptedBytes, String password) {
    if (encryptedBytes.length < 32) {
      throw Exception('Encrypted data is too short.');
    }
    
    final salt = encryptedBytes.sublist(0, 16);
    final iv = enc.IV(encryptedBytes.sublist(16, 32));
    final ciphertext = encryptedBytes.sublist(32);

    final keyBytes = deriveKey(password, salt);

    final encrypter = enc.Encrypter(
      enc.AES(enc.Key(keyBytes), mode: enc.AESMode.cbc),
    );
    
    final decrypted = encrypter.decryptBytes(enc.Encrypted(ciphertext), iv: iv);
    return Uint8List.fromList(decrypted);
  }
}
