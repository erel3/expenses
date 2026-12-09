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
  /// A Super Card summary counts a refund into "Покупка" (Σ|out| + Σ|in|): read signed, the gap
  /// fell onto a payment in dollars (2,93 $ shown as 1 033 944 ₸). Imported again, the copy read
  /// before as a Deposit Card's goes.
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
