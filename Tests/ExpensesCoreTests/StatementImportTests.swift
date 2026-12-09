@testable import ExpensesCore
import AppKit
import Foundation
import XCTest

/// A Freedom-like statement drawn as a PDF (made-up rows): its details wrap around the row in their
/// own column, which PDFKit's plain text mixes up. `StatementImport.text` hands the parser the
/// layout instead, and the rows come back whole.
final class StatementImportTests: XCTestCase {
  private struct Piece {
    let x: CGFloat, y: CGFloat, text: String
    init(_ x: CGFloat, _ y: CGFloat, _ text: String) {
      self.x = x
      self.y = y
      self.text = text
    }
  }

  private func pdf(_ pages: [[Piece]]) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "statement-\(UUID().uuidString).pdf")
    var box = CGRect(x: 0, y: 0, width: 595, height: 842)
    let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
    for page in pages {
      context.beginPDFPage(nil)
      NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
      for piece in page {
        // y is the line's middle, as the layout gives it. Arial: PDFKit reads the system font's
        // Cyrillic "к" back as "ĸ".
        NSAttributedString(string: piece.text, attributes: [.font: NSFont(name: "Arial", size: 9) ?? NSFont.systemFont(ofSize: 9)])
          .draw(at: CGPoint(x: piece.x, y: piece.y - 5))
      }
      NSGraphicsContext.current = nil
      context.endPDFPage()
    }
    context.closePDF()
    return url
  }

  func testAFreedomStatementComesBackRowByRow() throws {
    let file = try pdf([
      [
        Piece(480, 700, "www.bankffin.kz"),
        Piece(56, 514, "за период с 08.12.2025 по 08.12.2026"),
        Piece(59, 367, "Дата: 08.12.2026"),
        Piece(305, 294, "Платеж -100.00₸"),
        Piece(305, 274, "Покупка -50.00₸"),
      ],
      [
        Piece(70, 600, "07.12.2026 -100.00 ₸ KZT Платеж"),
        Piece(384, 612.7, "ТОО \"Shop\" За"),
        Piece(384, 600, "оплату товара"),
        Piece(384, 587.3, "заказ 0000000 Shop"),
        Piece(70, 560, "06.12.2026 -50.00 ₸ KZT Покупка SHOP ALMATY KZ"),
      ],
    ])
    defer { try? FileManager.default.removeItem(at: file) }
    let text = try StatementImport.text(of: file)
    XCTAssertTrue(text.hasPrefix("layout\n"))
    let lines = try Parser.parseStatement(text)
    let rows = lines.dropFirst().compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    XCTAssertEqual(rows.compactMap { $0["body"] as? String }, [
      "07.12.2026 -100.00 ₸ KZT Платеж\nТОО \"Shop\" За оплату товара заказ 0000000 Shop",
      "06.12.2026 -50.00 ₸ KZT Покупка\nSHOP ALMATY KZ",
    ])

    let folder = FileManager.default.temporaryDirectory.appending(path: "statements-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let result = try StatementImport.run(file, into: folder, id: "abc123")
    XCTAssertEqual(result.file.lastPathComponent, "freedom-2025-12-08_2026-12-08-abc123.json")
    let payments = Parser().reparse(try String(contentsOf: result.file, encoding: .utf8))
    XCTAssertEqual(payments.map(\.merchant), ["SHOP ALMATY KZ", "Shop"])
    XCTAssertTrue(payments.allSatisfy(\.isStatement))
  }

  /// A Freedom Super Card statement (made up): the operation of a row on hold wraps onto a second
  /// line ("Сумма в" / "обработке …", 6 pt under it), and the summary prints that amount unsigned.
  /// A Halyk account statement (made up, laid out as the bank's): one line per row, the description
  /// wrapped under it (a long shop name starting left of the column), checked against the totals per
  /// currency; a card row abroad takes the sub-account the totals say (dollars), a fee row the
  /// tenge one. A transfer to another card that arrives elsewhere as the owner's own is not spent.
  func testAHalykStatementIsRead() throws {
    let rows = [
      // date, y, description lines, amount, currency, in, out, fee, account, marker
      ("01.12.2026", 426.0, ["Операция оплаты у", "коммерсанта KINO.KZ"], "-1 000,00", "KZT", "0,00", "-1 000,00", "0,00", "000000******0000", ""),
      ("02.12.2026", 395.0, ["Операция оплаты у", "коммерсанта", "HANHOAKEONEKTEU(JOO)"], "-5 000,00", "KRW", "0,00", "-3,40", "0,00",
       "000000******0000", ""),
      ("03.12.2026", 364.0, ["Ежемесячная комиссия за", "обслуживание карточки"], "0,00", "", "0,00", "0,00", "-1 000,00", "000000******0000", ""),
      ("04.12.2026", 333.0, ["Перевод на другую карту"], "-10 000,00", "KZT", "0,00", "-10 000,00", "0,00", "KZ00000000000000000", "(KZT)"),
      ("05.12.2026", 302.0, ["Поступление перевода"], "5 000,00", "KZT", "5 000,00", "0,00", "0,00", "KZ00000000000000000", "(KZT)")
    ]
    var text = """
      layout
      1\t792.0\t340.0\tАО "Народный Банк Казахстана"
      1\t780.0\t340.0\twww.halykbank.kz
      1\t700.0\t25.0\tПериод выписки: с 01.12.2026 по 08.12.2026
      1\t690.0\t25.0\tФИО: TEST Дата формирования выписки: 09.12.2026
      1\t464.0\t32.3\tВсего:
      1\t451.5\t35.9\tKZT
      1\t451.5\t325.8\t5 000,00
      1\t451.5\t388.1\t-11 000,00
      1\t451.5\t447.6\t-1 000,00
      1\t439.0\t35.6\tUSD
      1\t439.0\t330.8\t0,00
      1\t439.0\t395.1\t-3,40
      1\t439.0\t457.9\t0,00

      """
    for row in rows {
      let (date, y, lines, amount, code, credit, debit, fee, account, marker) = row
      text += "1\t\(y)\t25.6\t\(date)\n1\t\(y)\t72.1\t\(date)\n"
      for (index, line) in lines.enumerated() { text += "1\t\(y - 9.2 * Double(index))\t\(index == 2 ? 99.8 : 125.0)\t\(line)\n" }
      text += "1\t\(y)\t225.0\t\(amount)\n"
      if !code.isEmpty { text += "1\t\(y)\t278.0\t\(code)\n" }
      text += "1\t\(y)\t330.0\t\(credit)\n1\t\(y)\t395.0\t\(debit)\n1\t\(y)\t455.0\t\(fee)\n1\t\(y)\t495.0\t\(account)\n"
      if !marker.isEmpty { text += "1\t\(y - 9.2)\t523.0\t\(marker)\n" }
    }
    let lines = try Parser.parseStatement(text)
    XCTAssertTrue(lines[0].contains(#""statement":"halyk""#) && lines[0].contains(#""from":"2026-12-01""#), lines[0])
    XCTAssertEqual(lines.count, 6)
    XCTAssertTrue(lines.contains { $0.contains(#"-5 000,00\tKRW\t0,00\t-3,40\t0,00\tUSD\nОперация оплаты у коммерсанта HANHOAKEONEKTEU(JOO)"#) })
    XCTAssertTrue(lines.contains { $0.contains(#"\t-1 000,00\tKZT\nЕжемесячная"#) })

    let pushes = Parser().reparse(lines.joined(separator: "\n"), rates: ["2026-12": ["usd": 0.002]])
    let read = pushes.sorted { $0.time < $1.time }.map { [$0.merchant ?? "", $0.shownCategory, $0.kind ?? "", String(Int($0.value ?? -1))] }
    XCTAssertEqual(read, [
      ["KINO.KZ", "other", "", "1000"],
      ["HANHOAKEONEKTEU(JOO)", "other", "", "1700"],
      ["Ежемесячная комиссия за обслуживание карточки", "fees", "", "1000"],
      ["Перевод на другую карту", "transfers", "", "10000"],
      ["Поступление перевода", "other", "income", "5000"]
    ])

    // The 10 000 arrives on another card as the owner's own: not spent.
    let arrived = #"{"time":"2026-12-04T15:00:00+05:00","app":"Freedom","title":"Пополнение с карты другого банка","subtitle":"","#
      + #""body":"+10 000 ₸\nДоступно 1 ₸\nПополнено Deposit Card **0000"}"#
    let both = Parser().reparse((lines + [arrived]).joined(separator: "\n"))
    let transfer = try XCTUnwrap(both.first { $0.app == "Halyk statement" && $0.transfer == true })
    XCTAssertEqual(transfer.kind, "own")
    // The owner's "not my own account" decides over the match.
    let answer = #"{"time":"2026-12-09T10:00:00+05:00","edit":"not-own","value":"\#(transfer.ownKey ?? "")"}"#
    XCTAssertNil(Parser().reparse((lines + [arrived]).joined(separator: "\n"), edits: answer)
      .first { $0.app == "Halyk statement" && $0.transfer == true }?.kind)

    // A total the rows do not make: refused.
    XCTAssertThrowsError(try Parser.parseStatement(text.replacingOccurrences(of: "-11 000,00", with: "-11 000,01")))
  }

  /// A Super Card summary counts a refund into "Покупка" (Σ|out| + Σ|in|): read signed, the gap
  /// fell onto a payment in dollars (2,93 $ shown as 1 033 944 ₸). Imported again, the copy read
  /// before as a Deposit Card's goes.
  /// Payments in another currency get the bank's tenge shared by their rates (2026-12-09 review):
  /// a Super Card sums a refund into "Покупка" unsigned, so a purchase and its refund share it by
  /// size, each its own way; a refund in the same Deposit Card statement nets, and no longer
  /// refuses the statement; a row on the issue day is kept and takes its share like any other.
  func testForeignRowsShareTheBanksTengeEachItsWay() throws {
    let head = { (card: String, said: String) in
      "layout\n1\t700.0\t56.7\tВыписка по карте \(card)\n1\t680.0\t56.7\tза период с 01.12.2026 по 08.12.2026\n"
        + "1\t660.0\t481.7\twww.bankffin.kz\n1\t640.0\t83.2\tДата: 08.12.2026\n1\t300.0\t259.9\tПокупка \(said)₸\n"
    }
    let row = { (y: Double, text: String) in "2\t\(y)\t70.1\t\(text)\n" }
    let rates: [String: [String: Double]] = ["2026-12": ["usd": 0.002]]  // 500 ₸ a dollar
    let tenge = { (text: String) -> [Double] in
      Parser().reparse(try Parser.parseStatement(text).joined(separator: "\n"), rates: rates)
        .filter { $0.currency == "$" }.sorted { $0.time > $1.time }.map { $0.value ?? .nan }
    }

    let superCard = head("Super Card", "-66,000.00") + row(610, "06.12.2026 -100.00 $ USD Покупка SHOP A")
      + row(584, "05.12.2026 +30.00 $ USD Покупка Возврат. Отмена покупки SHOP A") + row(558, "04.12.2026 -1,000.00 ₸ KZT Покупка SHOP B")
    XCTAssertEqual(try tenge(superCard), [50_000, -15_000])

    let refunded = head("Deposit Card", "-40.00") + row(610, "06.12.2026 -10.00 $ USD Покупка SHOP C")
      + row(584, "05.12.2026 +10.00 $ USD Покупка Возврат. Отмена покупки SHOP C")
    let both = try tenge(refunded)
    XCTAssertEqual(both.reduce(0, +), 40, accuracy: 0.001)
    XCTAssertEqual(both, [5_020, -4_980])

    let issueDay = head("Deposit Card", "-100,000.00") + row(610, "08.12.2026 -100.00 $ USD Покупка SHOP D")
      + row(584, "06.12.2026 -100.00 $ USD Покупка SHOP E")
    XCTAssertEqual(try tenge(issueDay), [50_000, 50_000], "the issue day's row is shown and shares the figure")
  }

  func testASuperCardSummaryCountsRefundsAndItsOldCopyGoes() throws {
    let text = """
      layout
      1\t700.0\t56.7\tВыписка по карте Super Card
      1\t680.0\t56.7\tза период с 01.12.2026 по 08.12.2026
      1\t660.0\t481.7\twww.bankffin.kz
      1\t640.0\t83.2\tДата: 08.12.2026
      1\t300.0\t259.9\tПокупка -1,575.00₸
      2\t610.7\t70.1\t06.12.2026 -1,000.00 ₸ KZT Покупка SHOP ALMATY KZ
      2\t584.6\t70.1\t05.12.2026 +300.00 ₸ KZT Покупка Возврат. Отмена покупки SHOP
      2\t558.4\t70.1\t04.12.2026 -2.93 $ USD Покупка CAFE HANOI VN
      """
    let lines = try Parser.parseStatement(text)
    XCTAssertTrue(lines[0].contains(#""foreign":{"Покупка":275}"#), lines[0])

    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let old = folder.appending(path: "freedom-old.json")
    let asDeposit = [lines[0].replacingOccurrences(of: "freedom-super", with: "freedom-deposit")]
      + lines.dropFirst().map { $0.replacingOccurrences(of: #""account":"freedom-super","#, with: "") }
    try asDeposit.joined(separator: "\n").write(to: old, atomically: true, encoding: .utf8)
    StatementImport.dropOldSuperCardCopy(of: Array(lines.dropLast()), at: old)
    XCTAssertTrue(FileManager.default.fileExists(atPath: old.path), "other rows: a Deposit Card statement stays")
    StatementImport.dropOldSuperCardCopy(of: lines, at: old)
    XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
  }

  func testASuperCardRowOnHoldIsRead() throws {
    let text = """
      layout
      1\t700.0\t56.7\tВыписка по карте Super Card
      1\t680.0\t56.7\tза период с 01.12.2026 по 08.12.2026
      1\t660.0\t481.7\twww.bankffin.kz
      1\t640.0\t83.2\tДата: 08.12.2026
      1\t300.0\t259.9\tПокупка -50.00₸
      1\t280.0\t259.9\tСумма в обработке 1,250.00₸
      2\t610.7\t70.4\t07.12.2026 -1,250.00 ₸ KZT Сумма в
      2\t604.4\t309.4\tобработке SHOP ALMATY KZ
      2\t578.4\t70.1\t06.12.2026 -50.00 ₸ KZT Покупка SHOP ALMATY KZ
      """
    let lines = try Parser.parseStatement(text)
    let rows = lines.dropFirst().compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    XCTAssertEqual(rows.compactMap { $0["body"] as? String }, [
      "07.12.2026 -1,250.00 ₸ KZT Сумма в обработке\nSHOP ALMATY KZ",
      "06.12.2026 -50.00 ₸ KZT Покупка\nSHOP ALMATY KZ",
    ])
    let payments = Parser().reparse(lines.joined(separator: "\n"))
    XCTAssertEqual(payments.map(\.value), [50, 1250])
    XCTAssertTrue(payments.allSatisfy { !$0.isNotSpending })

    // Its own account: the Super Card's notification folds into its row; a Deposit Card's of the
    // same tenge and day does not (no Deposit Card statement: it stays as it came).
    XCTAssertTrue(lines[0].contains(#""statement":"freedom-super""#))
    XCTAssertTrue(rows.allSatisfy { $0["account"] as? String == "freedom-super" })
    let push = { (card: String) in
      #"{"time":"2026-12-07T10:00:00+05:00","app":"Freedom","title":"Списана сумма за заказ Shop","subtitle":"","#
        + #""body":"-1 250 ₸\nДоступно 1 ₸\nСписано с \#(card) **0000"}"#
    }
    let both = Parser().reparse((lines + [push("Super Card"), push("Deposit Card")]).joined(separator: "\n"))
    XCTAssertEqual(both.compactMap(\.value).sorted(), [50, 1250, 1250])
    XCTAssertEqual(both.filter { $0.app == "Freedom" }.count, 1, "the Deposit Card's stays")
  }

  /// `EXPENSES_STATEMENTS=/dir just test`: every statement PDF in the folder (the owner's real ones,
  /// never in the repo) read as an import reads it; nothing is written.
  func testRealStatementsInAFolderAllRead() throws {
    guard let path = ProcessInfo.processInfo.environment["EXPENSES_STATEMENTS"] else { throw XCTSkip("EXPENSES_STATEMENTS not set") }
    let pdfs = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil)
      .filter { $0.pathExtension.lowercased() == "pdf" }
    XCTAssertFalse(pdfs.isEmpty)
    for pdf in pdfs {
      do {
        let lines = try Parser.parseStatement(StatementImport.text(of: pdf))
        print("\(pdf.lastPathComponent): \(lines.first ?? ""), \(lines.count - 1) rows")
      } catch {
        XCTFail("\(pdf.lastPathComponent): \(error)")
      }
    }
  }
}

final class PendingLinesTests: XCTestCase {
  /// Log Payment without iCloud keeps the notification on the device; the next read with the
  /// folder moves it into this install's data file, what the rules let through, and keeps nothing.
  func testKeptNotificationsMoveIntoTheDataFile() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let device = root.appending(path: "device")
    let folder = root.appending(path: "icloud")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let payment = #"{"time":"2026-12-09T10:00:00+05:00","app":"Kaspi.kz","title":"Kaspi Gold","subtitle":"","body":"Покупка: 1 000 ₸\nSHOP\nДоступно: 1 ₸"}"#
    let code = #"{"time":"2026-12-09T10:01:00+05:00","app":"Kaspi.kz","title":"Kaspi.kz","subtitle":"","body":"Вы совершаете платеж на 1 000 ₸. Код: 0000"}"#
    try PendingLines.keep(payment, in: device)
    try PendingLines.keep(code, in: device)
    try PendingLines.move(into: folder, rules: "", from: device)
    let written = try String(contentsOf: ICloud.dataFile(in: folder), encoding: .utf8)
    XCTAssertTrue(written.contains("SHOP"))
    XCTAssertFalse(written.contains("Код"), "a security code is never written")
    XCTAssertFalse(FileManager.default.fileExists(atPath: PendingLines.file(in: device).path))
    try PendingLines.move(into: folder, rules: "", from: device)  // nothing kept: nothing happens
  }
}
