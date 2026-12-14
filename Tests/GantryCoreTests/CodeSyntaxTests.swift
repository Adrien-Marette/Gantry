import Testing
@testable import GantryCore

@Suite("Code syntax tokenizer")
struct CodeSyntaxTests {
    @Test func loneAtSignDoesNotStall() {
        let code = "hello @ world"
        let tokens = CodeSyntaxTokenizer.tokens(for: code, language: nil)
        #expect(tokens.map(\.text).joined() == code)
        #expect(tokens.contains { $0.kind == .plain && $0.text.contains("@") })
    }

    @Test func markdownCodeWithAtSignsDoesNotStall() {
        let code = """
        - **PDF/print export**: styled with `@media print`.
        Co-Authored-By: Claude Code <noreply@anthropic.com>
        import x from "@types/react"
        @/components/Button
        @
        """
        for language in ["markdown", "md", "text", nil] {
            let tokens = CodeSyntaxTokenizer.tokens(for: code, language: language)
            #expect(tokens.map(\.text).joined() == code)
        }
    }

    @Test func malformedFragmentsTerminateAndPreserveText() {
        let code = "\"unterminated @ string\n'x\n`@media\n@@\n$$_ 12.5e+3 // @comment\n> @quote"
        for language in ["swift", "html", "css", "markdown", "json"] {
            let tokens = CodeSyntaxTokenizer.tokens(for: code, language: language)
            #expect(tokens.map(\.text).joined() == code)
        }
    }

    @Test func preservesEmptyLines() {
        #expect(CodeSyntaxTokenizer.tokens(for: "", language: nil).isEmpty)
        let code = "a\n\nb\n"
        let tokens = CodeSyntaxTokenizer.tokens(for: code, language: "text")
        #expect(tokens.map(\.text).joined() == code)
    }

    @Test func classifiesCommonTokens() {
        let code = "let value = 42 // note\nfoo(\"x@y\")"
        let tokens = CodeSyntaxTokenizer.tokens(for: code, language: "swift")
        #expect(tokens.map(\.text).joined() == code)
        #expect(tokens.contains(CodeSyntaxToken(text: "let", kind: .keyword)))
        #expect(tokens.contains { $0.text == "42" && $0.kind == .number })
        #expect(tokens.contains { $0.text == "// note" && $0.kind == .comment })
        #expect(tokens.contains { $0.text == "\"x@y\"" && $0.kind == .string })
        #expect(tokens.contains { $0.text == "foo" && $0.kind == .function })
    }
}
