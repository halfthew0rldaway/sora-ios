import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Native UIKit UIDocumentPickerViewController wrapper.
///
/// Replaces SwiftUI `.fileImporter` attached to zero-size background views, which has
/// known iOS 17 bugs causing the "Open" button to stay disabled for directories and
/// causing `.flac` / `.wav` / `.alac` files with generic UTTypes to be greyed out.
struct SoraDocumentPicker: UIViewControllerRepresentable {
    let contentTypes: [UTType]
    var allowsMultipleSelection: Bool = false
    var asCopy: Bool = false
    var onPick: ([URL]) -> Void
    var onCancel: () -> Void = {}

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: contentTypes,
            asCopy: asCopy
        )
        picker.delegate = context.coordinator
        picker.allowsMultipleSelection = allowsMultipleSelection
        picker.shouldShowFileExtensions = true
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: SoraDocumentPicker

        init(parent: SoraDocumentPicker) {
            self.parent = parent
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            parent.onPick(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}

enum SoraPickerTypes {
    static let folders: [UTType] = [.folder]

    /// Explicitly includes FLAC/WAV/AIFF/MP3/M4A plus `.data`/`.item` so iOS 17 never
    /// greys out lossless files downloaded from browsers, Telegram, or zip extractors.
    /// Non-audio selections are safely filtered inside `LibraryScanner.importAudioFiles`.
    static let audioFiles: [UTType] = {
        var types: [UTType] = [.audio, .mp3, .mpeg4Audio, .wav, .aiff]
        if let flac = UTType("org.xiph.flac") { types.append(flac) }
        for ext in [
            "flac", "alac", "m4a", "aac", "caf", "wav", "wave", "aif", "aiff", "aifc",
            "mp3", "mp4", "mov", "m4v", "3gp", "3g2", "m4b", "m4r", "ac3", "eac3", "amr", "au",
            "ogg", "oga", "opus", "spx", "webm", "mka", "wma", "wv", "ape", "dsf", "dff"
        ] {
            if let t = UTType(filenameExtension: ext), !types.contains(t) {
                types.append(t)
            }
        }
        types.append(.data)
        types.append(.item)
        return types
    }()

    static let playlists: [UTType] = {
        var types: [UTType] = [.m3uPlaylist, .plainText, .data]
        if let m3u8 = UTType(filenameExtension: "m3u8"), !types.contains(m3u8) {
            types.append(m3u8)
        }
        return types
    }()
}
