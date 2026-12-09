import AppKit
import ExpensesCore
import ExpensesUI
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
  let monitor = Monitor()
  private var window: NSWindow?
  private var quitKey: Any?

  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.mainMenu = Self.mainMenu()
    // ⌘Q closes the window like ⌘W (owner, 2026-12-08): quitting stops the widget's updates, so it
    // takes Settings → Quit Expenses (or the menu item). Logout and restart still quit: they do not
    // come through a key press.
    quitKey = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      let command = event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
      guard command, event.charactersIgnoringModifiers == "q" else { return event }
      self?.window?.performClose(nil)
      return nil
    }
    // A tapped subscription notification opens the window, also when started at login.
    SubscriptionNotifier.bringForward = { [weak self] in self?.showWindow() }
    monitor.start()
    #if !APPSTORE
    Updater.shared.start()
    #endif
    // Started at login: stay in the background for the widget. Started by hand: show the window.
    if SMAppService.mainApp.status != .enabled { showWindow() }
  }

  @objc func addExpense(_ sender: Any?) {
    showWindow()
    monitor.feed.wantsAdd = true
  }

  /// Opening the already running app from Finder, Spotlight or the Dock lands here.
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    showWindow()
    return false
  }

  /// The Dock icon shows while the window is open: an app with a window behaves like one
  /// (⌘Tab, Mission Control), and goes back to the background when it closes.
  private func showWindow() {
    if window == nil {
      let window = Self.paymentsWindow(ExpensesView(feed: monitor.feed) { [weak self] in
        MacSettings(importStatements: { self?.importStatements() })
      })
      window.setFrameAutosaveName("Payments")
      window.delegate = self
      self.window = window
    }
    monitor.read()
    NSApp.setActivationPolicy(.regular)
    NSApp.activate()
    window?.makeKeyAndOrderFront(nil)
  }

  /// Bank statements (Kaspi Gold, Freedom Deposit Card) chosen in an open panel (several at once); the result in an alert.
  private func importStatements() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.pdf]
    panel.allowsMultipleSelection = true
    panel.message = "Kaspi Gold, Freedom or Halyk statements (PDF, any language)"
    guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
    Task {
      let report = await monitor.importStatements(panel.urls)
      let alert = NSAlert()
      alert.messageText = report.title
      alert.informativeText = report.text
      alert.runModal()
    }
  }

  func windowWillClose(_ notification: Notification) {
    NSApp.setActivationPolicy(.accessory)
  }

  /// Key equivalents come from the main menu, also for a background app: without one ⌘W does
  /// nothing. ⌘W closes the window and keeps feeding the widget; so does ⌘Q (the key monitor above).
  static func mainMenu() -> NSMenu {
    let app = NSMenu()
    app.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    app.addItem(withTitle: "Quit Expenses", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
    let root = NSMenuItem()
    root.submenu = app
    // Text fields take ⌘C/⌘V/⌘X/⌘A/⌘Z only from an Edit menu (a name typed or pasted in New
    // Category did not paste, 2026-12-09).
    let edit = NSMenu(title: "Edit")
    edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
    redo.keyEquivalentModifierMask = [.command, .shift]
    edit.addItem(.separator())
    edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    let editItem = NSMenuItem()
    editItem.submenu = edit
    // ⌘N from any page (a toolbar button's shortcut works only while its page shows).
    let file = NSMenu(title: "File")
    file.addItem(withTitle: "Add Expense…", action: #selector(AppDelegate.addExpense(_:)), keyEquivalent: "n")
    let fileItem = NSMenuItem()
    fileItem.submenu = file
    let menu = NSMenu()
    menu.addItem(root)
    menu.addItem(fileItem)
    menu.addItem(editItem)
    return menu
  }

  static func paymentsWindow(_ view: some View) -> NSWindow {
    let host = NSHostingController(rootView: view)
    // The views' toolbars (Add Expense) and titles go into the window's own toolbar.
    host.sceneBridgingOptions = [.toolbars, .title]
    let window = NSWindow(contentViewController: host)
    window.title = "Expenses"
    window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
    window.toolbarStyle = .unified
    window.isReleasedWhenClosed = false
    window.setContentSize(NSSize(width: 780, height: 680))
    window.center()
    return window
  }
}

/// The Mac's part of the Settings tab, as Batteries' General pane has it: statements, start at
/// login (the widget stays current only while the app runs), alerts, update checks, the project page.
struct MacSettings: View {
  let importStatements: () -> Void
  @State private var openAtLogin = SMAppService.mainApp.status == .enabled
  #if !APPSTORE
  @State private var checksForUpdates = Updater.shared.checksAutomatically
  #endif
  @State private var notifies = SubscriptionNotifier.enabled
  @State private var error: String?

  var body: some View {
    Section("Statements") {
      Button("Import Statements…", action: importStatements)
    }
    Section {
      Toggle("Open at Login", isOn: Binding(get: { openAtLogin }, set: setOpenAtLogin))
      if let error { Text(error).font(.caption).foregroundStyle(.red) }
      Toggle("Notify About Subscriptions", isOn: Binding(get: { notifies }, set: {
        SubscriptionNotifier.enabled = $0
        notifies = $0
      }))
    } footer: {
      Text("Without Open at Login the widget stops updating after a restart.")
    }
    // The App Store updates its own copy: no updater there.
    #if !APPSTORE
    Section("Updates") {
      Toggle("Check for Updates Automatically", isOn: Binding(get: { checksForUpdates }, set: {
        Updater.shared.checksAutomatically = $0
        checksForUpdates = $0
      }))
      Button("Check for Updates Now") { Task { await Updater.shared.check(silent: false) } }
      Link("Expenses \(Updater.currentVersion) on GitHub", destination: Updater.page)
    }
    #endif
    Section {
      Button("Quit Expenses") { NSApp.terminate(nil) }
    } footer: {
      Text("⌘Q and ⌘W close the window; Expenses keeps the widget current. Quit stops it until Expenses opens again.")
    }
  }

  private func setOpenAtLogin(_ on: Bool) {
    do {
      if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
      error = nil
    } catch {
      self.error = error.localizedDescription
    }
    openAtLogin = SMAppService.mainApp.status == .enabled
  }
}
