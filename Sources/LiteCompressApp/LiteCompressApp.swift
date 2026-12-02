import AppKit
import SwiftUI

@main
@MainActor
enum LiteCompressApp {
    static func main() {
        ProcessInfo.processInfo.processName = "图片压缩"
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model = CompressorViewModel()
    private var window: NSWindow?
    private var keyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        configureMenus()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 580),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "图片压缩"
        window.contentMinSize = NSSize(width: 720, height: 480)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = FileDropHostingView(model: model)
        let toolbar = NSToolbar(identifier: "图片压缩工具栏")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        window.toolbar = toolbar
        window.center()
        self.window = window
        model.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            let eventType = event.type
            let keyCode = event.keyCode
            let modifiers = event.modifierFlags
            let handled = MainActor.assumeIsolated {
                self?.handleSpace(type: eventType, keyCode: keyCode, modifiers: modifiers) == true
            }
            return handled ? nil : event
        }
    }

    private func handleSpace(type: NSEvent.EventType, keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        guard keyCode == 49 else { return false }
        if type == .keyUp, model.keyboardPeek {
            model.keyboardPeek = false
            model.preview = .compressed
            return true
        }
        guard type == .keyDown, window?.isKeyWindow == true, window?.attachedSheet == nil,
              !(window?.firstResponder is NSTextView), model.result != nil,
              modifiers.intersection([.command, .option, .control]).isEmpty else { return false }
        model.keyboardPeek = true
        return true
    }

    func windowDidResignKey(_ notification: Notification) { model.keyboardPeek = false }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    }

    @objc private func openImage() { model.open() }
    @objc private func saveImage() { model.save() }
    @objc private func pasteImage() {
        if let editor = window?.firstResponder as? NSTextView { editor.paste(nil) }
        else { model.paste() }
    }

    private func configureMenus() {
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: title)
            bar.addItem(item)
            item.submenu = submenu
            return submenu
        }
        func command(_ menu: NSMenu, _ title: String, _ selector: Selector, _ key: String,
                     target: AnyObject? = nil) {
            let item = menu.addItem(withTitle: title, action: selector, keyEquivalent: key)
            item.target = target
        }
        let app = menu("图片压缩")
        command(app, "关于图片压缩", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), "", target: NSApp)
        app.addItem(.separator())
        command(app, "隐藏图片压缩", #selector(NSApplication.hide(_:)), "h", target: NSApp)
        command(app, "退出图片压缩", #selector(NSApplication.terminate(_:)), "q", target: NSApp)
        let file = menu("文件")
        command(file, "打开图片…", #selector(openImage), "o", target: self)
        command(file, "下载图片", #selector(saveImage), "s", target: self)
        command(file, "关闭窗口", #selector(NSWindow.performClose(_:)), "w")
        let edit = menu("编辑")
        command(edit, "撤销", Selector(("undo:")), "z")
        command(edit, "剪切", #selector(NSText.cut(_:)), "x")
        command(edit, "拷贝", #selector(NSText.copy(_:)), "c")
        command(edit, "粘贴", #selector(pasteImage), "v", target: self)
        command(edit, "全选", #selector(NSText.selectAll(_:)), "a")
        NSApp.mainMenu = bar
    }
}

extension AppDelegate: NSToolbarDelegate, NSMenuItemValidation {
    private var openIdentifier: NSToolbarItem.Identifier { .init("打开图片") }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, openIdentifier]
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, openIdentifier]
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        guard identifier == openIdentifier else { return nil }
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = "打开 / 换图"
        item.toolTip = "打开或更换图片（⌘O）"
        item.image = NSImage(systemSymbolName: "folder", accessibilityDescription: "打开图片")
        item.target = self
        item.action = #selector(openImage)
        return item
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(saveImage) { return model.canSave }
        if item.action == #selector(openImage) { return !model.saving }
        return true
    }
}


// 在原生拖放会话中读取文件 URL，使沙盒获得用户选中文件的访问权限。
@MainActor
private final class FileDropHostingView: NSHostingView<MainWindowView> {
    let model: CompressorViewModel

    init(model: CompressorViewModel) {
        self.model = model
        super.init(rootView: MainWindowView(model: model))
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("不支持从归档初始化拖放视图") }

    @available(*, unavailable)
    required init(rootView: MainWindowView) { fatalError("拖放视图需要工作区模型") }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        model.dropTarget = !model.saving
        return model.dropTarget ? .copy : []
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { model.dropTarget = false }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        model.dropTarget = false
        let items = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                          options: [.urlReadingFileURLsOnly: true])
        return model.drop(items?.compactMap { $0 as? URL } ?? [])
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) { model.dropTarget = false }
}
