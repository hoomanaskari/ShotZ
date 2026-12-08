import AnnotationKit
import AppKit
import UniformTypeIdentifiers

/// Menu and toolbar commands. They reach this controller through the
/// responder chain (canvas → window → controller).
extension EditorWindowController: EditorCommands, NSMenuItemValidation {
    private func finishEditing() {
        model.endCounterValueEditing(commit: true)
        if canvas.text.isEditingText { canvas.text.endEditing() }
        if store.isInteractive { store.commitInteractiveChange() }
    }

    /// The document to export: crop-tool drafts are not part of it.
    private var exportDocument: AnnotationDocument { store.document }

    // MARK: Output

    @objc func copyImage(_ sender: Any?) {
        finishEditing()
        let doc = exportDocument, name = documentTitle
        Task {
            do {
                try await exporterOut.copy(doc, name: name)
                flash(String(localized: "Copied"))
                if env.settings.editorCloseAfterCopy { window?.performClose(nil) }
            } catch { present(error) }
        }
    }

    @objc func saveImage(_ sender: Any?) {
        if env.isExternalFile {
            showSavePanel(closeAfterSave: env.settings.editorCloseAfterSave)
            return
        }
        finishEditing()
        let doc = exportDocument, name = documentTitle
        Task {
            do {
                guard let url = try await exporterOut.save(doc, name: name) else { return }
                flash(String(localized: "Saved to \(url.deletingLastPathComponent().lastPathComponent)"))
                if env.settings.editorCloseAfterSave { window?.performClose(nil) }
            } catch { present(error) }
        }
    }

    @objc func saveImageAs(_ sender: Any?) {
        showSavePanel(closeAfterSave: env.isExternalFile && env.settings.editorCloseAfterSave)
    }

    private func showSavePanel(closeAfterSave: Bool) {
        finishEditing()
        guard let window, !fileSaveInProgress else { return }
        fileSaveInProgress = true
        let doc = exportDocument, name = documentTitle
        Task {
            defer { fileSaveInProgress = false }
            do {
                guard let url = try await exporterOut.saveAs(doc, name: name, window: window) else { return }
                if env.isExternalFile {
                    savedFileDocument = doc
                    documentTitle = url.deletingPathExtension().lastPathComponent
                    window.title = documentTitle
                    window.representedURL = url
                }
                flash(String(localized: "Saved \(url.lastPathComponent)"))
                if closeAfterSave && store.document == doc { window.close() }
            } catch { present(error) }
        }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard env.isExternalFile else { return true }
        guard !fileSaveInProgress, sender.attachedSheet == nil else { return false }
        finishEditing()
        guard store.document != savedFileDocument else { return true }
        let alert = NSAlert()
        alert.messageText = String(localized: "Save changes to “\(documentTitle)” before closing?")
        alert.addButton(withTitle: String(localized: "Save…"))
        alert.addButton(withTitle: String(localized: "Cancel")).keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: String(localized: "Discard Changes")).hasDestructiveAction = true
        alert.beginSheetModal(for: sender) { [weak self] response in
            switch response {
            case .alertFirstButtonReturn: self?.showSavePanel(closeAfterSave: true)
            case .alertThirdButtonReturn: sender.close()
            default: break
            }
        }
        return false
    }

    @objc func printImage(_ sender: Any?) {
        finishEditing()
        guard let window else { return }
        do { try exporterOut.print(exportDocument, name: documentTitle, window: window) } catch { present(error) }
    }

    @objc func openImageFile(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        guard let window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK else { return }
            for url in panel.urls { self?.env.openImage(url) }
        }
    }

    @objc func newFromClipboard(_ sender: Any?) { env.openClipboard() }

    func makeDragFile() -> URL? {
        finishEditing()
        do { return try exporterOut.dragFile(exportDocument, name: documentTitle) } catch {
            present(error)
            return nil
        }
    }

    // MARK: Edit

    @objc func copy(_ sender: Any?) {
        // ⌘C with nothing selected copies the flattened image (SPEC §5.5).
        guard !model.selection.isEmpty else { copyImage(sender); return }
        writeSelectionToPasteboard()
    }

    @objc func cut(_ sender: Any?) {
        guard !model.selection.isEmpty else { return }
        writeSelectionToPasteboard()
        model.deleteSelection()
    }

    @objc func paste(_ sender: Any?) {
        let objects = ObjectPasteboard.read()
        guard !objects.isEmpty else { return }
        let offset = ObjectPasteboard.placementOffset(for: objects, in: store.document, step: store.document.defaultPasteOffset.dx)
        model.insert(objects, offset: offset, actionName: String(localized: "Paste"))
    }

    @objc func delete(_ sender: Any?) { model.deleteSelection() }
    @objc override func selectAll(_ sender: Any?) {
        if model.toolKind == .crop { model.setTool(.select) }
        model.selectAll()
    }
    @objc func duplicate(_ sender: Any?) { model.duplicateSelection() }

    private func writeSelectionToPasteboard() {
        do {
            try ObjectPasteboard.write(store.document.objects(withIDs: Set(model.selection)))
        } catch { present(error) }
    }

    // MARK: Arrange

    @objc func bringForward(_ sender: Any?) { model.arrange(.forward) }
    @objc func sendBackward(_ sender: Any?) { model.arrange(.backward) }
    @objc func bringToFront(_ sender: Any?) { model.arrange(.front) }
    @objc func sendToBack(_ sender: Any?) { model.arrange(.back) }

    // MARK: View

    @objc func zoomIn(_ sender: Any?) { zoomStep(1) }
    @objc func zoomOut(_ sender: Any?) { zoomStep(-1) }
    @objc func zoomToFit(_ sender: Any?) { zoomFit() }
    @objc func zoomToActualSize(_ sender: Any?) { setZoom(1) }
    @objc func toggleBackgroundPanel(_ sender: Any?) { toggleBackgroundPanelVisibility() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let hasSelection = !model.selection.isEmpty
        switch item.action {
        case #selector(cut(_:)), #selector(delete(_:)), #selector(duplicate(_:)),
             #selector(bringForward(_:)), #selector(sendBackward(_:)), #selector(bringToFront(_:)), #selector(sendToBack(_:)):
            return hasSelection
        case #selector(paste(_:)):
            return ObjectPasteboard.hasObjects
        case #selector(selectAll(_:)):
            return !store.document.objects.isEmpty
        case #selector(toggleBackgroundPanel(_:)):
            item.state = backgroundPanel == nil ? .off : .on
            return true
        default:
            return true
        }
    }

    // MARK: Feedback

    /// A brief confirmation over the canvas (ShotzToast; it also announces itself to VoiceOver).
    func flash(_ text: String, success: Bool = true) {
        guard let host = overlay.superview else { return }
        EditorControls.toast(text, in: host, success: success)
    }

    func present(_ error: Error) {
        log.error("Editor command failed: \(String(describing: error), privacy: .private)")
        guard let window else { return }
        NSAlert(error: error).beginSheetModal(for: window)
    }
}
