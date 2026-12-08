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
        return try coordinatedRead(url, presenter: presenter)
      } catch {
        throw LibraryError("Cannot read \(url.lastPathComponent): \(error.localizedDescription)")
      }
    }.joined(separator: "\n")
  }

  /// The files' texts joined, as they are on this device now: no download asked for or waited on,
  /// a file not there is left out. For an App Intent, which must never wait on iCloud.
  public static func present(_ urls: [URL]) -> String {
    urls.compactMap { try? String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
  }

  public static func coordinatedRead(_ file: URL, presenter: NSFilePresenter? = nil) throws -> String {
    var result: Result<String, Error> = .failure(CocoaError(.fileReadUnknown))
    var coordination: NSError?
    NSFileCoordinator(filePresenter: presenter).coordinate(readingItemAt: file, options: [], error: &coordination) { url in
      result = Result { try String(contentsOf: url, encoding: .utf8) }
    }
    if let coordination { throw coordination }
    return try result.get()
  }
}

public struct LibraryError: LocalizedError {
  public let errorDescription: String?
  public init(_ message: String) { errorDescription = message }
}
