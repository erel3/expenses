import Foundation

/// The texts the parser is given: every data file joined, every edits file joined, every rules file joined.
public struct Loaded: Equatable, Sendable {
  public var data: String
  public var edits: String
  public var rules = ""

  public init(data: String, edits: String, rules: String = "") {
    self.data = data
    self.edits = edits
    self.rules = rules
  }
}

/// Reading the iCloud files the same way on the Mac and the iPhone: coordinated reads (iCloud may
/// be replacing a file at that moment), evicted files asked for first. Never writes.
public enum Library {
  public static func load(_ files: ICloud.Files, presenter: NSFilePresenter? = nil) throws -> Loaded {
    Loaded(data: try read(files.data, presenter: presenter), edits: try read(files.edits, presenter: presenter),
           rules: try read(files.rules, presenter: presenter))
  }

  /// The files' texts joined.
  public static func read(_ urls: [URL], presenter: NSFilePresenter? = nil) throws -> String {
    try urls.map { url in
      // A file "Optimize Mac Storage" (or iOS) evicted is only a placeholder until asked for.
      try? FileManager.default.startDownloadingUbiquitousItem(at: url)
      do {
        return try coordinatedRead(url, presenter: presenter, conflicts: !isStatement(url))
      } catch {
        throw LibraryError("Cannot read \(url.lastPathComponent): \(error.localizedDescription)")
      }
    }.joined(separator: "\n")
  }

  /// The files' texts joined, as they are on this device now: no download asked for or waited on,
  /// a file not there is left out. For an App Intent, which must never wait on iCloud.
  public static func present(_ urls: [URL]) -> String {
    // swiftlint:disable:next optional_data_string_conversion
    urls.compactMap { url in (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } }.joined(separator: "\n")
  }

  /// `conflicts`: also the lines of iCloud's unresolved conflict versions of the file (two devices
  /// wrote it before seeing each other's copy: iCloud keeps one, the other only as a version). The
  /// files are append-only lines and a line read twice counts once, so the union loses nothing.
  /// Versions are read, never resolved: they stay in iCloud until an owning install merges them
  /// (ponytail: worth it if conflicts turn out to be common).
  public static func coordinatedRead(_ file: URL, presenter: NSFilePresenter? = nil, conflicts: Bool = false) throws -> String {
    var result: Result<String, Error> = .failure(CocoaError(.fileReadUnknown))
    var coordination: NSError?
    NSFileCoordinator(filePresenter: presenter).coordinate(readingItemAt: file, options: [], error: &coordination) { url in
      result = Result {
        // Lossy: a write torn inside a letter (Cyrillic is two bytes) must spoil that line only,
        // not stop every read of every device.
        // swiftlint:disable:next optional_data_string_conversion
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        guard conflicts else { return text }
        let others = (NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []).compactMap { version in
          try? String(contentsOf: version.url, encoding: .utf8)
        }
        return ([text] + others).joined(separator: "\n")
      }
    }
    if let coordination { throw coordination }
    return try result.get()
  }
}

extension Library {
  /// A statement file is written whole, once: never appended, so never a conflict to take lines from.
  static func isStatement(_ file: URL) -> Bool {
    let name = file.lastPathComponent
    return name.hasPrefix("kaspi-") || name.hasPrefix("freedom-") || name.hasPrefix("halyk-")
  }
}

public struct LibraryError: LocalizedError {
  public let errorDescription: String?
  public init(_ message: String) { errorDescription = message }
}
