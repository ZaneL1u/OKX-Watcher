import AppKit
import Foundation

final class PreferencesWindowController: NSWindowController {
    static let shared = PreferencesWindowController()

    private var onSave: ((OKXCredentials) -> Void)?

    private let apiField = NSTextField(string: "")
    private let secretField = NSSecureTextField(string: "")
    private let passField = NSSecureTextField(string: "")

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 220),
            styleMask: [.titled, .closable],
            backing: .buffered, defer: false)
        window.title = "OKX API 设置"
        super.init(window: window)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(onSave: @escaping (OKXCredentials) -> Void) {
        self.onSave = onSave
        // 预填
        if let existing = try? CredentialsStore.shared.load() {
            apiField.stringValue = existing.apiKey
            secretField.stringValue = existing.secretKey
            passField.stringValue = existing.passphrase
        }
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func setupUI() {
        guard let content = window?.contentView else { return }
        let vStack = NSStackView()
        vStack.orientation = .vertical
        vStack.spacing = 12
        vStack.translatesAutoresizingMaskIntoConstraints = false

        func labeled(_ label: String, field: NSView) -> NSView {
            let h = NSStackView(views: [NSTextField(labelWithString: label), field])
            h.orientation = .horizontal
            h.distribution = .fill
            h.spacing = 8
            (h.views.first as? NSTextField)?.alignment = .right
            (h.views.first as? NSTextField)?.frame.size.width = 90
            return h
        }

        apiField.placeholderString = "API Key"
        secretField.placeholderString = "Secret Key"
        passField.placeholderString = "Passphrase"

        let saveBtn = NSButton(title: "保存", target: self, action: #selector(saveAction))
        let delBtn = NSButton(title: "删除凭证", target: self, action: #selector(deleteAction))
        delBtn.bezelColor = .systemRed
        let btnRow = NSStackView(views: [saveBtn, delBtn])
        btnRow.spacing = 12

        vStack.addArrangedSubview(labeled("API Key", field: apiField))
        vStack.addArrangedSubview(labeled("Secret", field: secretField))
        vStack.addArrangedSubview(labeled("Passphrase", field: passField))
        vStack.addArrangedSubview(btnRow)

        content.addSubview(vStack)
        NSLayoutConstraint.activate([
            vStack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            vStack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            vStack.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
        ])
    }

    @objc private func saveAction() {
        let creds = OKXCredentials(
            apiKey: apiField.stringValue.trimmed(),
            secretKey: secretField.stringValue.trimmed(),
            passphrase: passField.stringValue.trimmed())
        do {
            try CredentialsStore.shared.save(creds)
            onSave?(creds)
            window?.close()
        } catch {
            presentErrorAlert("保存失败: \(error.localizedDescription)")
        }
    }

    @objc private func deleteAction() {
        do {
            try CredentialsStore.shared.delete()
            apiField.stringValue = ""
            secretField.stringValue = ""
            passField.stringValue = ""
        } catch {
            presentErrorAlert("删除失败: \(error.localizedDescription)")
        }
    }

    private func presentErrorAlert(_ msg: String) {
        let alert = NSAlert()
        alert.messageText = msg
        alert.runModal()
    }
}

extension String {
    fileprivate func trimmed() -> String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
