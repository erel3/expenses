import AppKit
import ExpensesCore

// `Expenses --import a.pdf b.pdf`: Kaspi Gold statements into the container, no window, then exit
// (the first bulk import; the window's gear menu does the same one at a time).
// `Expenses --migrate`: the old Shortcuts → Expenses files into the container (see `Migration`).
// `Expenses --reparse [folder]`: every file of the container (or `folder`) parsed again, one JSON
// line per entry on stdout (`just reparse` keeps them in ~/.local/share/expenses/payments.json),
// what the statement merge did on stderr. Reads only; run after a parser change.
// None in the App Store build: a sandboxed app reads only what the user picks.
#if !APPSTORE
let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.first == "--reparse" {
  let container = URL(filePath: NSHomeDirectory()).appending(path: "Library/Mobile Documents/iCloud~com~akim~expenses/Documents")
  let folder = arguments.dropFirst().first.map { URL(filePath: $0) } ?? container
  do {
    let loaded = try Library.load(ICloud.files(in: folder))
    let result = Reparse.reparse(loaded.data, edits: loaded.edits, rules: loaded.rules, rates: RateSource.cached(base: Currency.tenge))
    let lines = result.entries.map { JSON.object($0.json).serialized + "\n" }
    FileHandle.standardOutput.write(Data(lines.joined().utf8))
    // Every note but a same-day fold: next-day folds, drops, edge keeps, replaced rows.
    let notes = result.report.filter { $0.kind != .folded }.map { note in
      let value = note.value.map { String(format: "%.2f", $0) } ?? ""
      return "  \(note.event): \((note.time ?? "").prefix(16)) \(note.app ?? "") \(note.merchant ?? "") \(value)"
        + (note.row.map { " -> \($0)" } ?? "") + "\n"
    }
    FileHandle.standardError.write(Data(("statements: \(MergeNote.summary(result.report))\n" + notes.joined()).utf8))
    exit(0)
  } catch {
    print("\(error.localizedDescription)")
    exit(1)
  }
}
if arguments.first == "--import" || arguments.first == "--migrate" {
  guard let documents = ICloud.documents else {
    print("iCloud Drive is off for Expenses (or the app lacks its iCloud entitlement)")
    exit(1)
  }
  if arguments.first == "--migrate" {
    do {
      let copied = try Migration.copy(from: ICloud.legacyFolder, to: documents)
      print("copied \(copied.count) files into \(documents.path):")
      copied.forEach { print("  \($0)") }
      exit(0)
    } catch {
      print("\(error.localizedDescription)")
      exit(1)
    }
  }
  for path in arguments.dropFirst() {
    let pdf = URL(filePath: path)
    do {
      let result = try StatementImport.run(pdf, into: documents)
      print("\(pdf.lastPathComponent): \(result.rows) rows, \(result.from) to \(result.to) -> \(result.file.lastPathComponent)")
    } catch {
      print("\(pdf.lastPathComponent): \(error.localizedDescription)")
    }
  }
  exit(0)
}
#endif

// Background app (LSUIElement): no Dock icon while it only feeds the widget. Opening it from
// Finder or Spotlight shows the payments window, and the Dock icon with it.
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
