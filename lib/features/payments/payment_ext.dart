import 'package:cupertino_ui/cupertino_ui.dart';

import '../../core/database/app_database.dart';

extension PaymentMethodX on PaymentMethod {
  String get title => switch (this) {
    PaymentMethod.cash => 'Наличные',
    PaymentMethod.card => 'Карта',
    PaymentMethod.transfer => 'Перевод',
    PaymentMethod.other => 'Не указан',
  };

  IconData get icon => switch (this) {
    PaymentMethod.cash => CupertinoIcons.money_rubl_circle,
    PaymentMethod.card => CupertinoIcons.creditcard,
    PaymentMethod.transfer => CupertinoIcons.arrow_swap,
    PaymentMethod.other => CupertinoIcons.question_circle,
  };
}
