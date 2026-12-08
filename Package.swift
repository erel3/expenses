// swift-tools-version:6.2
import PackageDescription

let swift6: [SwiftSetting] = [.swiftLanguageMode(.v6)]

let package = Package(
  name: "Expenses",
  platforms: [.macOS(.v15), .iOS("27.0")],
  products: [
    .library(name: "ExpensesCore", targets: ["ExpensesCore"]),
    .library(name: "ExpensesUI", targets: ["ExpensesUI"]),
    .executable(name: "ExpensesApp", targets: ["ExpensesApp"]),
    .executable(name: "ExpensesWidget", targets: ["ExpensesWidget"])
  ],
  targets: [
    // What a notification, a typed payment or a statement row says: the rules, the statement
    // readers, the merge, corrections, subscriptions. Pure: text in, values out (parse.js ported).
    .target(name: "ExpensesParser", path: "Sources/ExpensesParser", swiftSettings: swift6),
    // Payments, the JavaScriptCore bridge to expenses-capture's parse.js, sums, the widget's store.
    .target(name: "ExpensesCore", dependencies: ["ExpensesParser"], path: "Sources/ExpensesCore", swiftSettings: swift6),
    // Views the app and the widget share.
    .target(name: "ExpensesUI", dependencies: ["ExpensesCore"], path: "Sources/ExpensesUI", swiftSettings: swift6),
    // The background app; `just app` wraps it and the widget into dist/Expenses.app.
    .executableTarget(
      name: "ExpensesApp",
      dependencies: ["ExpensesCore", "ExpensesUI"],
      path: "Sources/ExpensesApp",
      swiftSettings: swift6
    ),
    // The WidgetKit extension's binary. Extensions may only use extension-safe API.
    .executableTarget(
      name: "ExpensesWidget",
      dependencies: ["ExpensesCore", "ExpensesUI"],
      path: "Sources/ExpensesWidget",
      swiftSettings: swift6 + [.unsafeFlags(["-application-extension"])],
      // Xcode links every extension with entry point _NSExtensionMain: it sets up ExtensionFoundation,
      // then runs the @main Widget. Entered at main directly, the widget traps at launch (Batteries).
      linkerSettings: [.unsafeFlags(["-Xlinker", "-application_extension", "-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"])]
    ),
    // Made-up histories of any size for the perf and property tests (no real data).
    .target(name: "ExpensesTesting", path: "Tests/ExpensesTesting", swiftSettings: swift6),
    // Golden/: parse.js's recorded answers (record.mjs) the Swift parser is held to.
    .testTarget(
      name: "ExpensesParserTests",
      dependencies: ["ExpensesParser", "ExpensesTesting"],
      path: "Tests/ExpensesParserTests",
      exclude: ["Golden"],
      swiftSettings: swift6
    ),
    .testTarget(name: "ExpensesCoreTests", dependencies: ["ExpensesCore", "ExpensesTesting"], path: "Tests/ExpensesCoreTests", swiftSettings: swift6),
    .testTarget(name: "ExpensesUITests", dependencies: ["ExpensesUI", "ExpensesTesting"], path: "Tests/ExpensesUITests", swiftSettings: swift6)
  ]
)
