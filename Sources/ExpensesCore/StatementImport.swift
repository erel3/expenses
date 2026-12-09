import Foundation
import PDFKit

/// A bank statement (PDF: Kaspi Gold, Freedom Deposit Card; Russian, Kazakh or English) into the
/// container: its text through PDFKit, its rows through `Statements.parse`, written as
/// `<bank>-<from>_<to>[-<language>]-<install id>.json` ("kaspi-…", "freedom-…-en-…"). The same statement
/// again on this install replaces its own file; on another device it is that install's file (one
/// writer per file), and the two copies meet as overlapping statements do: through the rows' ids,
/// each day from the latest issued. The parser merges the pushes and manual entries of the days a
/// statement covers (the statement wins).
public enum StatementImport {
  public struct Result: Sendable {
    public let file: URL
    public let rows: Int
    public let from: String
    public let to: String
  }

  /// A Kaspi statement's plain text (every page joined; its stored rows are that text). Any other
  /// PDF as its layout: "layout", then "page\ty\tx\ttext" per line of text PDFKit finds (y from the
  /// bottom, the line's middle; x its left edge), which the parser puts back into rows (`layoutRows`):
  /// Freedom wraps a row's details around it, and the plain text mixes neighbouring rows up.
  public static func text(of pdf: URL) throws -> String {
    guard let document = PDFDocument(url: pdf) else { throw LibraryError("\(pdf.lastPathComponent) is not a PDF") }
    let plain = (0..<document.pageCount).map { document.page(at: $0)?.string ?? "" }.joined(separator: "\n")
    // A Halyk or Freedom statement may name Kaspi in a row (a transfer to a Kaspi card).
    if plain.contains("Kaspi"), !plain.contains("halykbank.kz"), !plain.contains("bankffin.kz") { return plain }
    var lines = ["layout"]
    for index in 0..<document.pageCount {
      guard let page = document.page(at: index),
            let all = page.selection(for: page.bounds(for: .mediaBox)) else { continue }
      for line in all.selectionsByLine() {
        let text = (line.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
          .replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\t", with: " ")
        guard !text.isEmpty else { continue }
        let bounds = line.bounds(for: page)
        lines.append(String(format: "%d\t%.1f\t%.1f\t", index + 1, bounds.midY, bounds.minX) + text)
      }
    }
    return lines.joined(separator: "\n")
  }

  /// Writes the statement into `folder` (the container). Only the importing install writes it.
  /// Each PDF read and written off the main thread (PDFKit over hundreds of pages, a coordinated
  /// write: the window stood still meanwhile), one line per file for the report.
  public static func run(_ pdfs: [URL], into folder: URL) async -> (lines: [String], imported: Int) {
    await Task.detached(priority: .userInitiated) {
      var imported = 0
      let lines = pdfs.map { pdf in
        let scoped = pdf.startAccessingSecurityScopedResource()
        defer { if scoped { pdf.stopAccessingSecurityScopedResource() } }
        do {
          let result = try run(pdf, into: folder)
          imported += 1
          // No file name: one shared from a bank's app has a made-up one.
          return "\(result.rows) rows, \(result.from) to \(result.to)"
        } catch {
          return "\(pdf.lastPathComponent): \(error.localizedDescription)"
        }
      }
      return (lines, imported)
    }.value
  }

  public static func run(_ pdf: URL, into folder: URL, id: String = ICloud.installID) throws -> Result {
    let lines = try Parser.parseStatement(text(of: pdf))
    guard let header = lines.first.flatMap({ try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }),
          let from = header["from"] as? String, let to = header["to"] as? String else {
      throw LibraryError("\(pdf.lastPathComponent): no statement period")
    }
    // "kaspi-gold" -> "kaspi", "freedom-deposit" -> "freedom", "freedom-super" stays (a Super Card
    // statement of the same days as a Deposit Card's is a file of its own); a Kazakh or English
    // copy is a file of its own.
    let statement = header["statement"] as? String ?? "kaspi-gold"
    let bank = ["kaspi-gold": "kaspi", "freedom-deposit": "freedom"][statement] ?? statement
    let language = (header["language"] as? String).map { "-\($0)" } ?? ""
    let file = folder.appending(path: "\(bank)-\(from)_\(to)\(language)-\(id).json")
    var coordination: NSError?
    var failure: Error?
    NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &coordination) { url in
      do {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url, options: .atomic)
      } catch {
        failure = error
      }
    }
    if let error = coordination ?? failure { throw error }
    if statement == "freedom-super" {
      // Any install's: the app reinstalled since gets a new install id.
      let prefix = "freedom-\(from)_\(to)\(language)-"
      let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
      for name in names where name.hasPrefix(prefix) && name.hasSuffix(".json") {
        dropOldSuperCardCopy(of: lines, at: folder.appending(path: name))
      }
    }
    return Result(file: file, rows: lines.count - 1, from: from, to: to)
  }

  /// Before 2026-12-08 a Super Card statement was read as a Deposit Card's (`freedom-…`, account
  /// `freedom-deposit`): imported again it would count twice. An old file of the same period, from
  /// any install, goes only when it holds exactly the same rows (a real Deposit Card statement of
  /// the same days never does), so nothing it held is lost.
  static func dropOldSuperCardCopy(of lines: [String], at old: URL) {
    let rows = { (lines: [String]) in
      lines.dropFirst().compactMap { line -> String? in
        guard let row = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { return nil }
        return "\(row["date"] ?? "")|\(row["seq"] ?? "")|\(row["body"] ?? "")"
      }.sorted()
    }
    var coordination: NSError?
    NSFileCoordinator().coordinate(writingItemAt: old, options: .forDeleting, error: &coordination) { url in
      guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
      let oldLines = text.split(separator: "\n").map(String.init)
      guard oldLines.first?.contains(#""statement":"freedom-deposit""#) == true, rows(oldLines) == rows(lines) else { return }
      try? FileManager.default.removeItem(at: url)
    }
  }
}

/// What importing some statements gave: a line per PDF, then (when any came in) what the merge did.
public struct ImportReport: Sendable {
  public var lines: [String]
  /// How many of the PDFs came in.
  public var imported: Int
  public let total: Int

  public init(lines: [String], imported: Int, total: Int) {
    self.lines = lines
    self.imported = imported
    self.total = total
  }

  /// The alert's title: never "Imported" when nothing was.
  public var title: String {
    imported == total ? "Imported" : imported == 0 ? "Import Failed" : "Imported \(imported) of \(total)"
  }

  public var text: String { lines.joined(separator: "\n") }
}

/// Statements shared to the iPhone's Share extension wait in the App Group until the app comes up
/// and imports them (an extension cannot open its app, nor should it write the iCloud files).
public enum StatementInbox {
  static var folder: URL { Store.directory.appending(path: "Inbox") }

  /// A copy of `pdf` (the sharing app's file goes away), under a name of its own.
  public static func put(_ pdf: URL) throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: pdf, to: folder.appending(path: "\(UUID().uuidString).pdf"))
  }

  public static func waiting() -> [URL] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    return names.filter { $0.hasSuffix(".pdf") }.sorted().map { folder.appending(path: $0) }
  }

  public static func clear(_ pdfs: [URL]) {
    for pdf in pdfs { try? FileManager.default.removeItem(at: pdf) }
  }
}

/// Notifications Log Payment could not put in iCloud (signed out, Expenses off in iCloud, the
/// container not ready, a write that failed): kept on the device, one per line, and moved into the
/// data file by the next read that has the folder. Capture first: a payment is never lost.
public enum PendingLines {
  private static let lock = NSLock()

  static func file(in directory: URL) -> URL { directory.appending(path: "pending-notifications.json") }

  public static func keep(_ line: String, in directory: URL = Store.directory) throws {
    let file = file(in: directory)
    try lock.withLock {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      if !FileManager.default.fileExists(atPath: file.path) { try Data().write(to: file) }
      let handle = try FileHandle(forWritingTo: file)
      defer { try? handle.close() }
      try handle.seekToEnd()
      try handle.write(contentsOf: Data((line + "\n").utf8))
    }
  }

  /// Moves the kept lines into this install's data file in `folder`, those the rules let through
  /// (read now: they may not have been readable when the line came); gone from the device only
  /// once written.
  public static func move(into folder: URL, rules: String, from directory: URL = Store.directory) throws {
    let file = file(in: directory)
    try lock.withLock {
      guard let data = try? Data(contentsOf: file), !data.isEmpty else { return }
      // swiftlint:disable:next optional_data_string_conversion
      let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
      for line in lines where Parser.shouldSave(line, rules: rules) {
        try ICloud.append(line, to: ICloud.dataFile(in: folder))
      }
      try FileManager.default.removeItem(at: file)
    }
  }
}
