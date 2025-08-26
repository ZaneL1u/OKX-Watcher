import AppKit
import Foundation

final class WatchlistEditorWindowController: NSWindowController {
    static let shared = WatchlistEditorWindowController()
    private let textView = NSTextView()
    private var onSave: (() -> Void)?

    private init() {
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 300),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        win.title = "编辑自选 (一行一个或逗号分隔)"
        super.init(window: win)
        setupUI()
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(onSave: @escaping () -> Void) {
        self.onSave = onSave
        textView.string = WatchlistStore.shared.load().joined(separator: "\n")
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func setupUI() {
        guard let content = window?.contentView else { return }
        let scroll = NSScrollView(frame: content.bounds)
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        scroll.documentView = textView
        textView.isVerticallyResizable = true
        textView.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        let saveBtn = NSButton(title: "保存", target: self, action: #selector(saveAction))
        saveBtn.bezelStyle = .rounded
        content.addSubview(scroll)
        content.addSubview(saveBtn)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        saveBtn.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
            saveBtn.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 8),
            saveBtn.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            saveBtn.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),
        ])
    }

    @objc private func saveAction() {
        let raw = textView.string
        let list = raw.components(separatedBy: CharacterSet(charactersIn: ",\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        WatchlistStore.shared.save(list)
        onSave?()
        window?.close()
    }
}
