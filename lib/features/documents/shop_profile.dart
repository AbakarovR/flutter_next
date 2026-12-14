import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Реквизиты автосервиса для шапки документов.
class ShopProfile {
  const ShopProfile({this.name = '', this.phone = '', this.address = ''});

  final String name;
  final String phone;
  final String address;
}

/// Хранит реквизиты в файле рядом с данными приложения.
/// Позже их стоит перенести в базу, чтобы они попадали в резервные копии
/// и синхронизировались между устройствами.
class ShopProfileStorage {
  ShopProfileStorage._();

  static const fileName = 'shop_profile.json';

  static Future<File?> _file() async {
    if (kIsWeb) return null;
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}${Platform.pathSeparator}$fileName');
  }

  static String _text(Object? value) => value is String ? value : '';

  static Future<ShopProfile> load() async {
    try {
      final file = await _file();
      if (file == null || !await file.exists()) return const ShopProfile();
      final json = jsonDecode(await file.readAsString());
      if (json is! Map) return const ShopProfile();
      return ShopProfile(
        name: _text(json['name']),
        phone: _text(json['phone']),
        address: _text(json['address']),
      );
    } catch (_) {
      return const ShopProfile();
    }
  }

  static Future<void> save(ShopProfile profile) async {
    final file = await _file();
    if (file == null) return;
    await file.writeAsString(
      jsonEncode({
        'name': profile.name,
        'phone': profile.phone,
        'address': profile.address,
      }),
      flush: true,
    );
  }
}
