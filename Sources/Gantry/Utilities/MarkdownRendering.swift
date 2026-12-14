import Foundation
import GantryCore
import SwiftUI

private final class AttributedStringBox {
    let value: AttributedString

    init(_ value: AttributedString) {
        self.value = value
    }
}

private enum MarkdownRenderCache {
    static let inline: NSCache<NSString, AttributedStringBox> = {
        let cache = NSCache<NSString, AttributedStringBox>()
        cache.countLimit = 2_000
        cache.totalCostLimit = 8 * 1_024 * 1_024
        return cache
    }()

    static let code: NSCache<NSString, AttributedStringBox> = {
        let cache = NSCache<NSString, AttributedStringBox>()
        cache.countLimit = 256
        cache.totalCostLimit = 32 * 1_024 * 1_024
        return cache
    }()
}

enum InlineMarkdown {
    static func attributed(_ text: String) -> AttributedString {
        let key = text as NSString
        if let cached = MarkdownRenderCache.inline.object(forKey: key) {
            return cached.value
        }
        let value = parse(text)
        MarkdownRenderCache.inline.setObject(
            AttributedStringBox(value),
            forKey: key,
            cost: text.utf8.count
        )
        return value
    }

    private static func parse(_ text: String) -> AttributedString {
        var result: AttributedString
        do {
            result = try AttributedString(
                markdown: text,
                options: AttributedString.MarkdownParsingOptions(
                    interpretedSyntax: .inlineOnlyPreservingWhitespace,
                    failurePolicy: .returnPartiallyParsedIfPossible
                )
            )
        } catch {
            return AttributedString(text)
        }

        for run in result.runs {
            guard let intent = run.inlinePresentationIntent else { continue }
            if intent.contains(.code) {
                result[run.range].font = .system(size: 12, weight: .regular, design: .monospaced)
                result[run.range].foregroundColor = Palette.ink
                result[run.range].backgroundColor = Palette.ink.opacity(0.06)
            }
        }
        for run in result.runs {
            if run.link != nil {
                result[run.range].foregroundColor = Palette.accent
                result[run.range].underlineStyle = .single
            }
        }
        return result
    }
}

enum CodeSyntax {
    static func highlighted(_ code: String, language: String?) -> AttributedString {
        let normalizedLanguage = (language ?? "").lowercased()
        let key = "\u{0}\(normalizedLanguage)\u{0}\(code)" as NSString
        if let cached = MarkdownRenderCache.code.object(forKey: key) {
            return cached.value
        }
        let value = highlightedUncached(code, language: language)
        MarkdownRenderCache.code.setObject(
            AttributedStringBox(value),
            forKey: key,
            cost: code.utf8.count
        )
        return value
    }

    private static func highlightedUncached(_ code: String, language: String?) -> AttributedString {
        if code.count > 30_000 {
            var plain = AttributedString(code)
            plain.foregroundColor = Palette.codePlain
            return plain
        }
        var result = AttributedString()
        for token in CodeSyntaxTokenizer.tokens(for: code, language: language) {
            var piece = AttributedString(token.text)
            piece.foregroundColor = color(for: token.kind)
            if let font = font(for: token.kind) {
                piece.font = font
            }
            result.append(piece)
        }
        return result
    }

    private static func color(for kind: CodeSyntaxTokenKind) -> Color {
        switch kind {
        case .plain: return Palette.codePlain
        case .comment: return Palette.codeComment
        case .string: return Palette.codeString
        case .number: return Palette.codeNumber
        case .keyword: return Palette.codeKeyword
        case .type: return Palette.codeType
        case .function: return Palette.codeFunction
        }
    }

    private static func font(for kind: CodeSyntaxTokenKind) -> Font? {
        switch kind {
        case .keyword: return keywordFont
        case .comment: return commentFont
        default: return nil
        }
    }

    private static let keywordFont = Font.system(size: 12, weight: .medium, design: .monospaced)
    private static let commentFont = Font.system(size: 12, weight: .regular, design: .monospaced)
}
