import AppKit
import ExpensesCore

// `Expenses --import a.pdf b.pdf`: Kaspi Gold statements into the container, no window, then exit
// (the first bulk import; the window's gear menu does the same one at a time).
// `Expenses --migrate`: the old Shortcuts → Expenses files into the container (see `Migration`).
// Neither in the App Store build: a sandboxed app reads only what the user picks.
#if !APPSTORE
let arguments = Array(CommandLine.arguments.dropFirst())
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
  do {
    let parser = try Parser()
    for path in arguments.dropFirst() {
      let pdf = URL(filePath: path)
      do {
        let result = try StatementImport.run(pdf, parser: parser, into: documents)
        print("\(pdf.lastPathComponent): \(result.rows) rows, \(result.from) to \(result.to) -> \(result.file.lastPathComponent)")
      } catch {
        print("\(pdf.lastPathComponent): \(error.localizedDescription)")
      }
    }
    exit(0)
  } catch {
    print("\(error)")
    exit(1)
  }
}
#endif

// Background app (LSUIElement): no Dock icon while it only feeds the widget. Opening it from
// Finder or Spotlight shows the payments window, and the Dock icon with it.
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
