import NarrationCore
import Foundation
import AppKit
import PDFKit

public enum DocumentReader {
    /// Canonical package bytes for recovery proofs. Uses the same bounded
    /// resource traversal and deterministic ordering as semantic intake.
    public static func unpackedEPUBData(at directory: URL) throws -> Data {
        guard directory.pathExtension.lowercased() == "epub",
              try directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else {
            throw EPUBReadError.malformed
        }
        return try EPUBContainer.data(at: directory)
    }

    public static func readSemantic(_ document: InputDocument, describeImages: Bool = false,
                                    recognize: PDFDocumentExtractor.Recognition? = nil,
                                    pdfPreview: PDFDocumentExtractor.Preview? = nil,
                                    progress: @escaping @Sendable (DocumentPreparationProgress) -> Void = { _ in }) async throws -> SemanticDocument {
        try Task.checkCancellation()
        progress(.init(stage: .readingFile))
        let data = try await NarrationPreparationWork.run {
            var coordinationError: NSError?
            var result: Result<Data, Error>?
            NSFileCoordinator().coordinate(readingItemAt: document.source, options: [], error: &coordinationError) { url in
                result = Result {
                    if document.kind == .epub { return try EPUBContainer.data(at: url) }
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size <= 512_000_000 else { throw DocumentProcessingError.extraction("This file exceeds the document byte budget.") }
                    return try Data(contentsOf: url)
                }
            }
            if let coordinationError { throw coordinationError }
            guard let result else { throw DocumentReadError.malformed }
            return try result.get()
        }
        let title = document.source.deletingPathExtension().lastPathComponent
        let semantic: SemanticDocument
        switch document.kind {
        case .pdf:
            semantic = try await PDFDocumentExtractor.extract(data: data, title: title, forceOCR: document.forcePDFOCR, recognize: recognize,
                preview: pdfPreview, progress: progress)
        case .epub:
            return try await EPUBDocumentExtractor.extract(data: data, title: title, describeImages: describeImages, progress: progress)
        case .text:
            semantic = try await NarrationPreparationWork.run {
                let decoded = try DocumentTextDecoder.decode(data, choice: document.textEncoding)
                return .init(title: title, blocks: try plainTextBlocks(decoded.text), warnings: decoded.warnings, extractorVersion: "Foundation-text-3/encoding-1/paragraphs-1",
                             links: SourceLinks.sanitize(SourceLinks.visibleURLs(in: decoded.text)))
            }
        case .markdown:
            semantic = try await NarrationPreparationWork.run {
                let decoded = try DocumentTextDecoder.decode(data, choice: document.textEncoding)
                let text = decoded.text
                let parsed = try AttributedString(markdown: text, options: .init(interpretedSyntax: .full, failurePolicy: .throwError),
                                                  baseURL: document.source.deletingLastPathComponent())
                // Authored link labels win over bare-URL duplicates in sanitize.
                var linkCandidates: [(label: String, url: String)] = []
                for run in parsed.runs {
                    if let url = run.link { linkCandidates.append((String(parsed[run.range].characters), url.absoluteString)) }
                }
                linkCandidates += SourceLinks.visibleURLs(in: text)
                return .init(title: title, blocks: try markdownBlocks(parsed, checkpoint: { try NarrationWorkCheckpoint.check() }), warnings: decoded.warnings, extractorVersion: "Foundation-Markdown-semantic-2/encoding-1/inline-code-1",
                             links: SourceLinks.sanitize(linkCandidates))
            }
        case .rtf:
            semantic = try await NarrationPreparationWork.run {
                guard data.starts(with: Data(#"{\rtf"#.utf8)) else { throw DocumentReadError.malformed }
                let attributed = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
                var linkCandidates: [(label: String, url: String)] = []
                attributed.enumerateAttribute(.link, in: NSRange(attributed.string.startIndex..., in: attributed.string)) { value, range, _ in
                    guard let value else { return }
                    let label = String(attributed.string[Range(range, in: attributed.string)!])
                    if let url = value as? URL { linkCandidates.append((label, url.absoluteString)) }
                    else if let str = value as? String { linkCandidates.append((label, str)) }
                }
                linkCandidates += SourceLinks.visibleURLs(in: attributed.string)
                return .init(title: title, blocks: [.init(kind: .paragraph, text: attributed.string.replacingOccurrences(of: "\u{fffc}", with: ""), origin: .authored)], extractorVersion: "Foundation-RTF-1",
                             links: SourceLinks.sanitize(linkCandidates))
            }
        }
        guard semantic.blocks.contains(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { throw DocumentReadError.emptyText }
        let parent = document.source.deletingLastPathComponent().resolvingSymlinksInPath()
        return try await DocumentImages.enrich(semantic, pdfData: document.kind == .pdf ? data : nil, enabled: describeImages, progress: progress,
            fetch: { url in
                guard url.isFileURL, url.standardizedFileURL.path.hasPrefix(parent.path + "/"),
                      url.resolvingSymlinksInPath() == url.standardizedFileURL,
                      (try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])).isRegularFile == true,
                      (try url.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0 <= 2_000_000 else { throw DocumentReadError.malformed }
                return try await NarrationPreparationWork.run { try Data(contentsOf: url) }
            })
    }

    /// Blank lines are authored paragraph boundaries. Keep their exact separators in
    /// the preceding block so concatenating retained blocks reconstructs the text.
    /// A single newline remains inside its paragraph (including verse/list lines).
    static func plainTextBlocks(_ text: String) throws -> [ContentBlock] {
        let expression = try NSRegularExpression(pattern: #"(?>\r\n|[\r\n])(?:[ \t]*(?>\r\n|[\r\n]))+"#)
        let ns = text as NSString
        var ends: [Int] = [], exceeded = false
        var interruption: Error?
        expression.enumerateMatches(in: text, options: [.reportProgress], range: NSRange(location: 0, length: ns.length)) { match, _, stop in
            do { try NarrationWorkCheckpoint.check() }
            catch { interruption = error; stop.pointee = true; return }
            if let match {
                if ends.count >= 100_000 { exceeded = true; stop.pointee = true; return }
                ends.append(NSMaxRange(match.range))
            }
        }
        if let interruption { throw interruption }
        try NarrationWorkCheckpoint.check()
        guard !exceeded else { throw DocumentProcessingError.extraction("The text exceeds the paragraph budget. No text was truncated.") }
        var blocks: [ContentBlock] = [], start = 0, cursor = 0
        for end in ends + [ns.length] where end > cursor {
            try NarrationWorkCheckpoint.check()
            let part = ns.substring(with: NSRange(location: cursor, length: end - cursor))
            cursor = end
            if !part.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                blocks.append(.init(kind: .paragraph, text: ns.substring(with: NSRange(location: start, length: end - start)), origin: .authored)); start = end
            }
        }
        // A trailing whitespace-only remainder still belongs to the last block.
        if start < ns.length, let last = blocks.popLast() {
            blocks.append(.init(kind: .paragraph, text: last.text + ns.substring(from: start), origin: .authored))
        }
        return blocks
    }

    public static func bookCover(_ document: InputDocument) throws -> Data? {
        guard document.kind == .epub || document.kind == .pdf else { return nil }
        try NarrationWorkCheckpoint.check()
        var error: NSError?, result: Result<Data?, Error>?
        NSFileCoordinator().coordinate(readingItemAt: document.source, options: [], error: &error) { url in
            result = Result {
                try NarrationWorkCheckpoint.check()
                if document.kind == .epub { return try EPUBDocumentExtractor.coverImage(data: EPUBContainer.data(at: url)) }
                guard (try url.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? Int.max <= 512_000_000 else { throw DocumentReadError.malformed }
                return try PDFCoverImage.read(url)
            }
        }
        if let error { throw error }
        guard let result else { throw DocumentReadError.malformed }
        try NarrationWorkCheckpoint.check()
        return try result.get()
    }

    public static func decodeText(_ data: Data, encoding: TextFileEncoding = .automatic) throws -> String {
        try DocumentTextDecoder.decode(data, choice: encoding).text
    }

    public static func markdownBlocks(_ parsed: AttributedString) -> [ContentBlock] {
        markdownBlocks(parsed, checkpoint: {})
    }
    static func markdownBlocks(_ parsed: AttributedString, checkpoint: () throws -> Void) rethrows -> [ContentBlock] {
        var blocks: [ContentBlock] = [], current = "", identity: Int?, kind: ContentBlock.Kind = .paragraph, level: Int?, containsInlineCode = false
        func flush() {
            if !current.isEmpty { blocks.append(.init(kind: kind, text: current, headingLevel: level, origin: .authored, containsInlineCode: containsInlineCode)) }
            current = ""; containsInlineCode = false
        }
        for run in parsed.runs {
            try checkpoint()
            let text = String(parsed[run.range].characters).replacingOccurrences(of: "\u{fffc}", with: "")
            if let image = run.imageURL {
                flush()
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    blocks.append(.init(kind: .caption, text: text, narrationText: "Image description: " + text, imageURL: image, origin: .authored))
                }
                continue
            }
            let component = run.presentationIntent?.components.first
            if component?.identity != identity { flush(); identity = component?.identity }
            containsInlineCode = containsInlineCode || run.inlinePresentationIntent?.contains(.code) == true
            kind = .paragraph; level = nil
            if let intent = run.presentationIntent {
                for component in intent.components {
                    switch component.kind {
                    case .header(let value): kind = .heading; level = value
                    case .listItem: kind = .listItem
                    case .codeBlock: kind = .code
                    case .blockQuote: kind = .quote
                    case .table: kind = .table
                    default: break
                    }
                }
            }
            current += text
        }
        flush()
        return blocks
    }

    /// A coordinated read makes File Provider failures explicit; bytes are never
    /// interpreted as an empty document after a read/coordination failure.
    public static func read(_ document: InputDocument) throws -> String {
        try Task.checkCancellation()
        var coordinationError: NSError?
        var result: Result<String, Error>?
        NSFileCoordinator().coordinate(readingItemAt: document.source, options: [], error: &coordinationError) { url in
            result = Result { try extract(url, kind: document.kind, encoding: document.textEncoding) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw DocumentReadError.malformed }
        let text = NarrationText.clean(try result.get())
        try Task.checkCancellation()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw DocumentReadError.emptyText }
        return text
    }

    private static func extract(_ url: URL, kind: DocumentKind, encoding: TextFileEncoding) throws -> String {
        switch kind {
        case .text, .markdown:
            let data = try Data(contentsOf: url)
            let text = try decodeText(data, encoding: encoding)
            if kind == .text { return text }
            let parsed = try AttributedString(markdown: text,
                options: .init(interpretedSyntax: .full, failurePolicy: .throwError))
            return projectMarkdown(parsed)
        case .rtf:
            let data = try Data(contentsOf: url)
            guard data.starts(with: Data("{\\rtf".utf8)) else { throw DocumentReadError.malformed }
            let parsed = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
            return parsed.string.replacingOccurrences(of: "\u{fffc}", with: "")
        case .epub:
            return try EPUBDocumentExtractor.read(data: EPUBContainer.data(at: url), title: url.deletingPathExtension().lastPathComponent)
                .document.blocks.map(\.text).joined(separator: "\n\n")
        case .pdf:
            guard let pdf = PDFDocument(url: url) else { throw DocumentReadError.malformed }
            guard !pdf.isLocked else { throw DocumentReadError.encryptedPDF }
            var pages: [String] = []
            for index in 0..<pdf.pageCount {
                try Task.checkCancellation()
                guard let page = pdf.page(at: index) else { throw DocumentReadError.malformed }
                pages.append(page.string ?? "")
            }
            let text = pages.joined(separator: "\n\n")
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw DocumentReadError.emptyPDF }
            return text
        }
    }

    /// Foundation strips block separators from `.characters`. Presentation
    /// intent identities preserve paragraphs/headings/list items without a parser.
    public static func projectMarkdown(_ parsed: AttributedString) -> String {
        var text = ""
        var previousBlock: Int?
        for run in parsed.runs {
            let block = run.presentationIntent?.components.first?.identity
            if !text.isEmpty, let block, let previousBlock, block != previousBlock { text += "\n\n" }
            text += String(parsed[run.range].characters).replacingOccurrences(of: "\u{fffc}", with: "")
            if let block { previousBlock = block }
        }
        return text
    }
}
