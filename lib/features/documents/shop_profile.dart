import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/utils/error_log.dart';

/// Реквизиты автосервиса для шапки документов.
class ShopProfile {
  const ShopProfile({this.name = '', this.phone = '', this.address = ''});

  factory ShopProfile.fromJson(Map<Object?, Object?> json) {
    String text(String key) {
      final value = json[key];
      return value is String ? value : '';
    }

    return ShopProfile(
      name: text('name'),
      phone: text('phone'),
      address: text('address'),
    );
  }

  final String name;
  final String phone;
  final String address;

  bool get isEmpty => name.isEmpty && phone.isEmpty && address.isEmpty;

  Map<String, String> toJson() => {
    'name': name,
    'phone': phone,
    'address': address,
  };
}

/// Хранит реквизиты в файле рядом с данными приложения.
/// В резервную копию они попадают отдельным разделом «shop».
class ShopProfileStorage {
  ShopProfileStorage._();

  static const fileName = 'shop_profile.json';

  static Future<File?> _file() async {
    if (kIsWeb) return null;
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}$fileName');
  }

  static Future<ShopProfile> load() async {
    try {
      final file = await _file();
      if (file == null || !await file.exists()) return const ShopProfile();
      final json = jsonDecode(await file.readAsString());
      return json is Map ? ShopProfile.fromJson(json) : const ShopProfile();
    } catch (_) {
      return const ShopProfile();
    }
  }

  static Future<void> save(ShopProfile profile) async {
    final file = await _file();
    if (file == null) return;
    await file.writeAsString(jsonEncode(profile.toJson()), flush: true);
  }

  /// Возвращает реквизиты из проверенной резервной копии. В старых копиях
  /// раздела «shop» нет: тогда текущие реквизиты не трогаем.
  static Future<void> restoreFromBackup(String contents) async {
    try {
      final root = jsonDecode(contents);
      final shop = root is Map ? root['shop'] : null;
      if (shop is! Map) return;
      final profile = ShopProfile.fromJson(shop);
      if (!profile.isEmpty) await save(profile);
    } catch (e, s) {
      // Данные уже восстановлены: из-за реквизитов это не отменяем.
      await ErrorLog.write(e, s);
    }
  }
}
