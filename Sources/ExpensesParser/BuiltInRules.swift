import Foundation
// One rule per line, as the rules files hold them.
// swiftlint:disable line_length

/// The rules that come with the app (each bank format ever seen), in the rules files' own JSON
/// shape: data, not code, so a user can read them, switch one off and teach their own alike.
/// First matching rule wins: specific ones before general ones. `example`: a made-up
/// notification in the bank's real format (RulesTests reads every one).
enum BuiltInRules {
  static let json = #"""
[
  {"id":"kaspi-code","app":"Kaspi","kind":"dont-save","when":{"body":{"starts":"Вы совершаете платеж","contains":"Код:"}},"example":{"title":"Kaspi Gold","body":"Вы совершаете платеж в SHOP 1 500 ₸\nКод: 000000"}},
  {"id":"kaspi-money-in","app":"Kaspi","kind":"money-in","account":"kaspi-gold","when":{"title":{"starts":"Kaspi Gold"},"body":{"starts":"Пополнение:"}},"amount":{"after":"Пополнение:"},"merchant":{"lineAfter":"Пополнение:"},"example":{"title":"Kaspi Gold","body":"Пополнение: 5 000 ₸\nПример П.\nДоступно: 1 ₸"}},
  {"id":"kaspi-purchase","app":"Kaspi","kind":"payment","account":"kaspi-gold","when":{"title":{"starts":"Kaspi Gold"},"body":{"line":"Покупка:"}},"amount":{"after":"Покупка:"},"local":"brackets","merchant":{"lineAfter":"Покупка:"},"example":{"title":"Kaspi Gold","body":"Покупка: 95,88 $ (43 674,30 ₸)\nSOME SHOP\nДоступно: 1 ₸"}},
  {"id":"kaspi-refund","app":"Kaspi","kind":"refund","account":"kaspi-gold","when":{"title":{"starts":"Kaspi Gold"},"body":{"line":"Отмена покупки:"}},"amount":{"after":"Отмена покупки:"},"local":"brackets","merchant":{"lineAfter":"Отмена покупки:"},"example":{"title":"Kaspi Gold","body":"Отмена покупки: 204,50 ₸\nWOLT.COM\nДоступно: 1 ₸"}},
  {"id":"kaspi-deposit-interest","app":"Kaspi","kind":"money-in","when":{"title":{"starts":"Депозиты"},"body":{"contains":"Проценты"}},"amount":{"after":"+"},"merchant":{"title":true},"example":{"title":"Депозиты","body":"Kaspi Депозит D-000\nПроценты за ноябрь:\n+1 234,56 ₸\nНа Депозите: 1 ₸"}},
  {"id":"kaspi-limits","app":"Kaspi","kind":"ignore","when":{"body":{"starts":["Вы изменили лимит","Превышен лимит","Ограничения сняты","Ваша покупка отклонена"]}},"example":{"title":"Kaspi Gold","body":"Ваша покупка отклонена системой безопасности Kaspi.kz"}},
  {"id":"kaspi-notices","app":"Kaspi","kind":"ignore","when":{"title":{"starts":["Kaspi Бонус","Магазин на Kaspi.kz","Kaspi Рестораны","Удаленная оплата","Госуслуги"]}},"example":{"title":"Kaspi Рестораны","body":"Ваш счет Кафе оплачен"}},
  {"id":"freedom-own","app":"Freedom","kind":"own","account":"freedom-deposit","when":{"title":{"contains":"своими счетами"}},"amount":{"start":true},"merchant":{"title":true},"example":{"title":"Перевод между своими счетами","body":"+20 485,35 ₸\nДоступно 1 ₸\nПополнено Deposit Card **0000"}},
  {"id":"freedom-top-up","app":"Freedom","kind":"own","account":"freedom-deposit","when":{"title":{"starts":"Пополнение с карты другого банка"},"body":{"starts":"+"}},"amount":{"start":true},"merchant":{"title":true},"example":{"title":"Пополнение с карты другого банка","body":"+5 000 ₸\nДоступно 1 ₸\nПополнено Deposit Card **0000"}},
  {"id":"freedom-deposit-interest","app":"Freedom","kind":"money-in","account":"freedom-deposit","when":{"title":{"starts":"Вознаграждение по депозиту"}},"amount":{"start":true},"merchant":{"title":true},"example":{"title":"Вознаграждение по депозиту Deposit Card","body":"+1,23 ₸\nПроценты за 01.11 - 30.11\nПополнено KZ00000"}},
  {"id":"freedom-refund","app":"Freedom","kind":"refund","account":"freedom-deposit","when":{"title":{"starts":"Возврат"},"body":{"starts":"+"}},"amount":{"start":true},"merchant":{"titleAfter":["за заказ","за","Покупка","Перевод"]},"example":{"title":"Возврат денег за заказ Arbuz.kz","body":"+588 ₸\nARBUZ\nДоступно 1 KZT\nПополнено Deposit Card **0000"}},
  {"id":"freedom-transfer","app":"Freedom","kind":"transfer","account":"freedom-deposit","when":{"title":{"starts":"Перевод "},"body":{"starts":["-","−"]}},"amount":{"start":true},"merchant":{"titleAfter":["Перевод"]},"example":{"title":"Перевод Пример П.","body":"-10 000 ₸\nДоступно 1 ₸\nСписано с Deposit Card **0000"}},
  {"id":"freedom-payment","app":"Freedom","kind":"payment","account":"freedom-deposit","when":{"body":{"starts":["-","−"]}},"amount":{"start":true},"merchant":{"titleAfter":["за заказ","за","Покупка","Перевод"]},"example":{"title":"Списана сумма за заказ Arbuz.kz","body":"-16 586 ₸\nДоступно 1 ₸\nСписано с Deposit Card **0000"}},
  {"id":"freedom-cashback","app":"Freedom","kind":"ignore","when":{"title":{"starts":["Кешбэк","Отмена кешбэка","Зафиксировали рекорд по кешбэкам","Ваш уровень"]}},"example":{"title":"Кешбэк за покупку","body":"+165,8 ₸\nARBUZ"}},
  {"id":"freedom-notices","app":"Freedom","kind":"ignore","when":{"title":{"starts":["Ошибка оплаты","Заказ ","Изменения в заказе","Отслеживайте заказ","Оцените нас","Выписка готова"]}},"example":{"title":"Заказ оформлен","body":"Ваш заказ №0000000 оплачен и будет доставлен в течение 40 минут."}},
  {"id":"freedom-transfer-delivered","app":"Freedom","kind":"ignore","when":{"body":{"contains":"Перевод поступил"}},"example":{"title":"Перевод Пример П.","body":"10 000 ₸\nПеревод поступил! 😋"}},
  {"id":"freedom-card-added","app":"Freedom","kind":"ignore","when":{"body":{"contains":"успешно добавлена"}},"example":{"title":"Freedom","body":"Ваша карта 0000***0000 успешно добавлена в SHOP, US"}},
  {"id":"halyk-money-in","app":"Halyk","kind":"money-in","when":{"body":{"starts":"You received a transfer:"}},"amount":{"regex":"^You received a transfer:\\s*(?<amount>[\\d\\s]+(?:[.,]\\d+)?)\\s*(?<currency>\\S+?)\\.\\s+(?<merchant>[^:]+?)\\.*(?::\\s*[\\s\\S]*)?$"},"example":{"title":"","body":"You received a transfer: 5 000 ₸. Пример Примерович П..: note"}}
]
"""#
  // swiftlint:enable line_length

  static let all: [Rule] = {
    guard let rules = try? JSONDecoder().decode([Rule].self, from: Data(json.utf8)) else {
      preconditionFailure("the built-in rules do not decode")
    }
    return rules
  }()
}
