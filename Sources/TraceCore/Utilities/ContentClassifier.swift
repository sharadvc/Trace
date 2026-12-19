import Foundation
import UniformTypeIdentifiers

/// Classifies files into semantic `FileKindCategory` buckets using UTType and file extension.
public enum ContentClassifier {
    public static func classify(uti: String?, fileExtension: String) -> FileKindCategory {
        let ext = fileExtension.lowercased()

        switch ext {
        case "dmg", "iso", "img", "sparseimage", "sparsebundle", "pkg", "mpkg":
            return .diskImage
        case "app":
            return .application
        case "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "zst", "lz4", "xip":
            return .archive
        case "xls", "xlsx", "csv", "tsv", "numbers", "ods":
            return .spreadsheet
        case "ppt", "pptx", "key", "odp":
            return .presentation
        case "ttf", "otf", "woff", "woff2", "ttc":
            return .font
        case "pdf", "doc", "docx", "rtf", "rtfd", "pages", "txt", "md", "markdown", "epub", "odt":
            return .document
        case "swift", "py", "js", "ts", "tsx", "jsx", "rs", "go", "c", "h", "cpp", "hpp", "m", "mm",
             "java", "kt", "rb", "sh", "zsh", "bash", "json", "yaml", "yml", "toml", "xml", "sql",
             "html", "css", "scss", "ipynb", "patch", "diff":
            return .code
        default:
            break
        }

        let resolvedType: UTType?
        if let uti, let t = UTType(uti) {
            resolvedType = t
        } else if !ext.isEmpty {
            resolvedType = UTType(filenameExtension: ext)
        } else {
            resolvedType = nil
        }

        guard let type = resolvedType else { return .other }

        if type.conforms(to: .diskImage) { return .diskImage }
        if type.conforms(to: .applicationBundle) || type.conforms(to: .application) { return .application }
        if type.conforms(to: .archive) || type.conforms(to: .zip) || type.conforms(to: .gzip) { return .archive }
        if type.conforms(to: .spreadsheet) { return .spreadsheet }
        if type.conforms(to: .presentation) { return .presentation }
        if type.conforms(to: .font) { return .font }
        if type.conforms(to: .image) { return .image }
        if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
        if type.conforms(to: .audio) { return .audio }
        if type.conforms(to: .sourceCode) || type.conforms(to: .script) || type.conforms(to: .json) || type.conforms(to: .yaml) {
            return .code
        }
        if type.conforms(to: .pdf) || type.conforms(to: .text) || type.conforms(to: .rtf) || type.conforms(to: .epub) {
            return .document
        }

        return .other
    }
}
