import Foundation

/// The owner's data from the old layout (iCloud Drive → Shortcuts → Expenses, written by the Log
/// Payment shortcut) into the app's container, under the same names. Run on the Mac, which is the
/// one writer of these copies; run again after the automation moved to the app's own action, to
/// bring what the shortcut wrote in between (a line read twice is one line: same id).
public enum Migration {
  /// Copies every data and edits file, checks each copy reads back the same, returns their names.
  public static func copy(from old: URL, to new: URL) throws -> [String] {
    let files = ICloud.files(in: old)
    return try (files.data + files.edits).map { source in
      try? FileManager.default.startDownloadingUbiquitousItem(at: source)
      let text = try Library.coordinatedRead(source)
      let target = new.appending(path: source.lastPathComponent)
      var coordination: NSError?
      var failure: Error?
      NSFileCoordinator().coordinate(writingItemAt: target, options: .forReplacing, error: &coordination) { url in
        do {
          try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
          try Data(text.utf8).write(to: url, options: .atomic)
        } catch {
          failure = error
        }
      }
      if let error = coordination ?? failure { throw error }
      guard try Library.coordinatedRead(target) == text else {
        throw LibraryError("\(source.lastPathComponent): the copy does not read the same")
      }
      return source.lastPathComponent
    }
  }
}
