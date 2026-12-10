import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 用 UIKit 的文档选择器替代 SwiftUI 的 fileImporter。
///
/// 两个理由：
/// 1. SwiftUI 的 fileImporter 在部分 iPadOS 上 completion 不回调，表现为「点了没反应」
/// 2. asCopy: true 让系统把文件复制到 App 的临时目录，
///    不用再处理 iCloud 下载和安全作用域继承，读取失败的概率大幅降低
struct DocumentPicker: UIViewControllerRepresentable {

    let onPick: ([URL]) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.plainText, .text, .data],
            asCopy: true
        )
        picker.allowsMultipleSelection = true
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {

        let onPick: ([URL]) -> Void
        let onCancel: () -> Void

        init(onPick: @escaping ([URL]) -> Void, onCancel: @escaping () -> Void) {
            self.onPick = onPick
            self.onCancel = onCancel
        }

        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onCancel()
        }
    }
}
