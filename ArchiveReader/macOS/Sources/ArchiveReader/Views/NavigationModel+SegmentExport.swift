import Foundation

extension NavigationModel {
    var canPrepareCombinedSegments: Bool {
        !showingSegmentExport && segmentExportPreparation == nil && rootStore.root != nil
            && selectedFiles.count >= 2 && selectedFiles.allSatisfy { $0.fileType == "PDF" && $0.tags.itemType == nil }
    }

    func prepareCombinedSegments() {
        guard canPrepareCombinedSegments, let root = rootStore.root else { return }
        let selected = selectedFiles
        let files = library.files
        let adopted = library.usesCatalogue
        let protecting = zoteroProtectedFolders(selected)
        let id = UUID()
        let task = Task.detached(priority: .userInitiated) {
            try SegmentPDFExport.prepare(selected, within: files, root: root,
                                         adopted: adopted, protectedFolders: protecting)
        }
        segmentExportPreparation = (id, task)
        showingSegmentExport = true
        Task { [weak self] in
            let result = await task.result
            guard let self, segmentExportPreparation?.id == id else { return }
            segmentExportPreparation = nil
            switch result {
            case .success(let draft):
                guard rootStore.root == root else {
                    segmentExportError = "The archive folder changed. Select the segments again."
                    return
                }
                segmentExport = draft
            case .failure(let error):
                segmentExportError = error.localizedDescription
            }
        }
    }

    func dismissSegmentExport() {
        segmentExportPreparation?.task.cancel()
        segmentExportPreparation = nil
        segmentExport = nil
        segmentExportError = nil
    }

    func reportSegmentExport(_ message: String) {
        statusMessage = message
        if !message.isEmpty { announce(message) }
    }
}
