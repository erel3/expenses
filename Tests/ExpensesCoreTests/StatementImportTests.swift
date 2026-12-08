@testable import ExpensesCore
import AppKit
import Foundation
import XCTest

/// A Freedom-like statement drawn as a PDF (made-up rows): its details wrap around the row in their
/// own column, which PDFKit's plain text mixes up. `StatementImport.text` hands parse.js the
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
    let parser = try Parser(script: String(contentsOf: Fixtures.parseJS, encoding: .utf8))
    let lines = try parser.parseStatement(text)
    let rows = lines.dropFirst().compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    XCTAssertEqual(rows.compactMap { $0["body"] as? String }, [
      "07.12.2026 -100.00 ₸ KZT Платеж\nТОО \"Shop\" За оплату товара заказ 0000000 Shop",
      "06.12.2026 -50.00 ₸ KZT Покупка\nSHOP ALMATY KZ",
    ])

    let folder = FileManager.default.temporaryDirectory.appending(path: "statements-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: folder) }
    let result = try StatementImport.run(file, parser: parser, into: folder, id: "abc123")
    XCTAssertEqual(result.file.lastPathComponent, "freedom-2025-12-08_2026-12-08-abc123.json")
    let payments = try parser.reparse(String(contentsOf: result.file, encoding: .utf8))
    XCTAssertEqual(payments.map(\.merchant), ["SHOP ALMATY KZ", "Shop"])
    XCTAssertTrue(payments.allSatisfy(\.isStatement))
  }

  /// `EXPENSES_STATEMENTS=/dir just test`: every statement PDF in the folder (the owner's real ones,
  /// never in the repo) read as an import reads it, by parse.js and by the Swift parser; nothing
  /// is written.
  func testRealStatementsInAFolderAllRead() throws {
    guard let path = ProcessInfo.processInfo.environment["EXPENSES_STATEMENTS"] else { throw XCTSkip("EXPENSES_STATEMENTS not set") }
    let parser = try Parser(script: String(contentsOf: Fixtures.parseJS, encoding: .utf8))
    let pdfs = try FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil)
      .filter { $0.pathExtension.lowercased() == "pdf" }
    XCTAssertFalse(pdfs.isEmpty)
    for pdf in pdfs {
      do {
        let text = try StatementImport.text(of: pdf)
        let lines = try parser.parseStatement(text)
        print("\(pdf.lastPathComponent): \(lines.first ?? ""), \(lines.count - 1) rows")
        // The Swift parser reads every line the same (architecture v2: parse.js retires).
        XCTAssertEqual(try Statements.parse(text), lines.compactMap { JSON.parse($0) }, pdf.lastPathComponent)
      } catch {
        XCTFail("\(pdf.lastPathComponent): \(error)")
      }
    }
  }
}
