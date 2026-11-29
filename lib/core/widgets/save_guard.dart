import 'package:flutter/widgets.dart';

/// Не даёт запустить сохранение повторно, пока предыдущее не закончилось.
/// Защищает от двойного тапа по «Готово»: иначе приход или продажа
/// записались бы дважды.
mixin SaveGuard<T extends StatefulWidget> on State<T> {
  bool _saving = false;

  Future<void> guarded(Future<void> Function() action) async {
    if (_saving) return;
    _saving = true;
    try {
      await action();
    } finally {
      _saving = false;
    }
  }
}
