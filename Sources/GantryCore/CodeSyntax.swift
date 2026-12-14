import Foundation

public enum CodeSyntaxTokenKind: Hashable, Sendable {
    case plain
    case comment
    case string
    case number
    case keyword
    case type
    case function
}

public struct CodeSyntaxToken: Hashable, Sendable {
    public var text: String
    public var kind: CodeSyntaxTokenKind

    public init(text: String, kind: CodeSyntaxTokenKind) {
        self.text = text
        self.kind = kind
    }
}

/// Pure tokenizer behind the app's code-block syntax highlighting.
///
/// Every branch of the scanner advances `index` by at least one character, so
/// no fence content (a lone `@`, malformed strings, truncated tokens) can stall
/// the main thread while a response is rendered.
public enum CodeSyntaxTokenizer {
    public static func tokens(for code: String, language: String?) -> [CodeSyntaxToken] {
        let profile = LanguageProfile(language: language)
        var tokens: [CodeSyntaxToken] = []
        for (lineIndex, line) in code.components(separatedBy: "\n").enumerated() {
            if lineIndex > 0 {
                emit("\n", kind: .plain, into: &tokens)
            }
            tokenize(line, profile: profile, into: &tokens)
        }
        return tokens
    }

    private static func emit(
        _ text: String,
        kind: CodeSyntaxTokenKind,
        into tokens: inout [CodeSyntaxToken]
    ) {
        guard !text.isEmpty else { return }
        if let last = tokens.last, last.kind == kind {
            tokens[tokens.count - 1].text += text
        } else {
            tokens.append(CodeSyntaxToken(text: text, kind: kind))
        }
    }

    private static func tokenize(
        _ line: String,
        profile: LanguageProfile,
        into tokens: inout [CodeSyntaxToken]
    ) {
        let characters = Array(line)
        var index = 0

        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if profile.lineCommentMarkers.contains(where: { trimmed.hasPrefix($0) }) {
            emit(String(characters), kind: .comment, into: &tokens)
            return
        }
        if profile.language == "html", trimmed.hasPrefix("<!--") {
            emit(line, kind: .comment, into: &tokens)
            return
        }

        while index < characters.count {
            let character = characters[index]

            if character == " " || character == "\t" {
                var end = index
                while end < characters.count, characters[end] == " " || characters[end] == "\t" {
                    end += 1
                }
                emit(String(characters[index..<end]), kind: .plain, into: &tokens)
                index = end
                continue
            }

            if profile.lineCommentMarkers.contains(where: { marker in
                matches(marker, at: index, in: characters)
            }) {
                emit(String(characters[index...]), kind: .comment, into: &tokens)
                break
            }

            if isQuote(character), profile.usesStrings {
                let end = max(scanString(from: index, in: characters, quote: character), index + 1)
                emit(String(characters[index..<end]), kind: .string, into: &tokens)
                index = end
                continue
            }

            if character.isNumber {
                var end = index + 1
                while end < characters.count,
                      characters[end].isNumber || characters[end] == "." || characters[end] == "_"
                        || characters[end] == "x" || characters[end] == "e"
                        || characters[end] == "+" || characters[end] == "-" {
                    if characters[end] == "+" || characters[end] == "-",
                       !(characters[end - 1] == "e" || characters[end - 1] == "E") {
                        break
                    }
                    end += 1
                }
                emit(String(characters[index..<end]), kind: .number, into: &tokens)
                index = end
                continue
            }

            if isIdentifierStart(character) {
                // Start at index + 1 so the scanner always makes progress even
                // if a future start character is not accepted by the body test.
                var end = index + 1
                while end < characters.count, isIdentifierBody(characters[end]) {
                    end += 1
                }
                let word = String(characters[index..<end])
                let kind: CodeSyntaxTokenKind
                if profile.keywords.contains(word) {
                    kind = .keyword
                } else if profile.types.contains(word)
                    || (word.first?.isUppercase == true && word.count > 1) {
                    kind = .type
                } else if nextNonSpaceCharacter(after: end, in: characters) == "(" {
                    kind = .function
                } else {
                    kind = .plain
                }
                emit(word, kind: kind, into: &tokens)
                index = end
                continue
            }

            emit(String(character), kind: .plain, into: &tokens)
            index += 1
        }
    }

    private static func matches(_ marker: String, at index: Int, in characters: [Character]) -> Bool {
        let markerCharacters = Array(marker)
        guard index + markerCharacters.count <= characters.count else { return false }
        for offset in markerCharacters.indices {
            if characters[index + offset] != markerCharacters[offset] { return false }
        }
        return true
    }

    private static func scanString(from start: Int, in characters: [Character], quote: Character) -> Int {
        var index = start + 1
        var escaped = false
        while index < characters.count {
            let character = characters[index]
            if escaped {
                escaped = false
                index += 1
                continue
            }
            if character == "\\" {
                escaped = true
                index += 1
                continue
            }
            if character == quote {
                return index + 1
            }
            index += 1
        }
        return characters.count
    }

    private static func isQuote(_ character: Character) -> Bool {
        character == "\"" || character == "'" || character == "`"
    }

    private static func isIdentifierStart(_ character: Character) -> Bool {
        character.isLetter || character == "_" || character == "$" || character == "@"
    }

    private static func isIdentifierBody(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_" || character == "$"
            || character == "@"
    }

    private static func nextNonSpaceCharacter(after index: Int, in characters: [Character]) -> Character? {
        var cursor = index
        while cursor < characters.count {
            let character = characters[cursor]
            if character != " " && character != "\t" { return character }
            cursor += 1
        }
        return nil
    }
}

struct LanguageProfile {
    let language: String
    let lineCommentMarkers: [String]
    let keywords: Set<String>
    let types: Set<String>
    let usesStrings: Bool

    init(language: String?) {
        let raw = (language ?? "").lowercased()
        let normalized: String
        switch raw {
        case "swift": normalized = "swift"
        case "js", "javascript", "jsx", "mjs", "cjs": normalized = "javascript"
        case "ts", "typescript", "tsx": normalized = "typescript"
        case "py", "python": normalized = "python"
        case "sh", "bash", "zsh", "shell", "console": normalized = "shell"
        case "json": normalized = "json"
        case "html", "xml", "svg": normalized = "html"
        case "css", "scss": normalized = "css"
        case "c", "h": normalized = "c"
        case "cpp", "c++", "hpp", "objc", "objective-c": normalized = "cpp"
        case "rs", "rust": normalized = "rust"
        case "go", "golang": normalized = "go"
        case "sql": normalized = "sql"
        case "yml", "yaml": normalized = "yaml"
        case "md", "markdown": normalized = "markdown"
        default: normalized = raw.isEmpty ? "plain" : raw
        }
        self.language = normalized

        switch normalized {
        case "swift":
            lineCommentMarkers = ["//"]
            keywords = Self.swiftKeywords
            types = Self.swiftTypes
            usesStrings = true
        case "javascript", "typescript":
            lineCommentMarkers = ["//"]
            keywords = normalized == "typescript" ? Self.tsKeywords : Self.jsKeywords
            types = Self.jsTypes
            usesStrings = true
        case "python":
            lineCommentMarkers = ["#"]
            keywords = Self.pythonKeywords
            types = Self.pythonTypes
            usesStrings = true
        case "shell":
            lineCommentMarkers = ["#"]
            keywords = Self.shellKeywords
            types = ["echo", "cd", "ls", "git", "npm", "swift", "claude"]
            usesStrings = true
        case "c", "cpp":
            lineCommentMarkers = ["//"]
            keywords = Self.cKeywords
            types = Self.cTypes
            usesStrings = true
        case "rust":
            lineCommentMarkers = ["//"]
            keywords = Self.rustKeywords
            types = Self.rustTypes
            usesStrings = true
        case "go":
            lineCommentMarkers = ["//"]
            keywords = Self.goKeywords
            types = Self.goTypes
            usesStrings = true
        case "sql":
            lineCommentMarkers = ["--"]
            keywords = Self.sqlKeywords
            types = []
            usesStrings = true
        case "yaml":
            lineCommentMarkers = ["#"]
            keywords = []
            types = []
            usesStrings = true
        case "json":
            lineCommentMarkers = []
            keywords = ["true", "false", "null"]
            types = []
            usesStrings = true
        case "html":
            lineCommentMarkers = []
            keywords = []
            types = []
            usesStrings = true
        case "css":
            lineCommentMarkers = ["//"]
            keywords = []
            types = []
            usesStrings = true
        case "markdown":
            lineCommentMarkers = [">"]
            keywords = []
            types = []
            usesStrings = false
        default:
            lineCommentMarkers = ["//", "#"]
            keywords = []
            types = []
            usesStrings = true
        }
    }

    static let swiftKeywords: Set<String> = [
        "actor", "associatedtype", "async", "await", "break", "case", "catch", "class",
        "continue", "convenience", "default", "defer", "deinit", "do", "else", "enum",
        "extension", "fallthrough", "false", "fileprivate", "final", "for", "func", "guard",
        "if", "import", "in", "indirect", "init", "inout", "internal", "is", "let", "mutating",
        "nonisolated", "nil", "open", "operator", "private", "protocol", "public", "repeat",
        "required", "rethrows", "return", "self", "Self", "some", "static", "struct",
        "subscript", "super", "switch", "throw", "throws", "true", "try", "typealias",
        "var", "where", "while", "willSet", "didSet", "any", "consume", "borrowing"
    ]

    static let swiftTypes: Set<String> = [
        "String", "Int", "Double", "Float", "Bool", "Array", "Dictionary", "Set",
        "Optional", "Result", "Error", "View", "Color", "URL", "Date", "UUID",
        "Task", "MainActor", "Sendable", "Codable", "Hashable", "Identifiable"
    ]

    static let jsKeywords: Set<String> = [
        "async", "await", "break", "case", "catch", "class", "const", "continue",
        "debugger", "default", "delete", "do", "else", "export", "extends", "false",
        "finally", "for", "from", "function", "get", "if", "import", "in", "instanceof",
        "let", "new", "null", "of", "return", "set", "static", "super", "switch",
        "this", "throw", "true", "try", "typeof", "undefined", "var", "void", "while", "yield"
    ]

    static let tsKeywords: Set<String> = jsKeywords.union([
        "interface", "implements", "enum", "type", "namespace", "public", "private",
        "protected", "readonly", "declare", "abstract", "as", "satisfies", "keyof", "infer"
    ])

    static let jsTypes: Set<String> = [
        "Promise", "Array", "Object", "String", "Number", "Boolean", "Map", "Set",
        "Response", "Request", "Error", "Date", "Record", "Partial", "Readonly"
    ]

    static let pythonKeywords: Set<String> = [
        "and", "as", "assert", "async", "await", "break", "class", "continue", "def",
        "del", "elif", "else", "except", "False", "finally", "for", "from", "global",
        "if", "import", "in", "is", "lambda", "None", "nonlocal", "not", "or", "pass",
        "raise", "return", "True", "try", "while", "with", "yield", "match", "case"
    ]

    static let pythonTypes: Set<String> = [
        "str", "int", "float", "bool", "list", "dict", "tuple", "set", "Exception",
        "Path", "Optional", "Any", "Callable"
    ]

    static let shellKeywords: Set<String> = [
        "if", "then", "elif", "else", "fi", "for", "while", "do", "done", "case",
        "esac", "function", "in", "return", "export", "local", "echo", "set", "unset"
    ]

    static let cKeywords: Set<String> = [
        "auto", "break", "case", "char", "class", "const", "continue", "default",
        "delete", "do", "double", "else", "enum", "explicit", "extern", "false", "float",
        "for", "friend", "goto", "if", "inline", "int", "long", "namespace", "new",
        "nullptr", "operator", "private", "protected", "public", "register", "return",
        "short", "signed", "sizeof", "static", "struct", "switch", "template", "this",
        "throw", "true", "try", "typedef", "typename", "union", "unsigned", "using",
        "virtual", "void", "volatile", "while"
    ]

    static let cTypes: Set<String> = [
        "std", "string", "vector", "map", "shared_ptr", "unique_ptr", "size_t", "uint32_t",
        "int64_t", "Juce", "juce", "String", "Component"
    ]

    static let rustKeywords: Set<String> = [
        "as", "async", "await", "break", "const", "continue", "crate", "dyn", "else",
        "enum", "extern", "false", "fn", "for", "if", "impl", "in", "let", "loop",
        "match", "mod", "move", "mut", "pub", "ref", "return", "self", "Self", "static",
        "struct", "super", "trait", "true", "type", "unsafe", "use", "where", "while"
    ]

    static let rustTypes: Set<String> = [
        "String", "Vec", "Option", "Result", "Box", "Arc", "Rc", "HashMap", "HashSet",
        "usize", "isize", "u8", "u16", "u32", "u64", "i32", "i64", "f32", "f64", "bool", "str"
    ]

    static let goKeywords: Set<String> = [
        "break", "case", "chan", "const", "continue", "default", "defer", "else",
        "fallthrough", "for", "func", "go", "goto", "if", "import", "interface", "map",
        "package", "range", "return", "select", "struct", "switch", "type", "var",
        "nil", "true", "false"
    ]

    static let goTypes: Set<String> = [
        "string", "int", "int64", "uint", "uint64", "float64", "bool", "byte", "rune",
        "error", "any", "Context", "Reader", "Writer"
    ]

    static let sqlKeywords: Set<String> = [
        "SELECT", "FROM", "WHERE", "INSERT", "INTO", "VALUES", "UPDATE", "SET", "DELETE",
        "CREATE", "TABLE", "INDEX", "DROP", "ALTER", "JOIN", "LEFT", "RIGHT", "INNER",
        "OUTER", "ON", "AS", "AND", "OR", "NOT", "NULL", "GROUP", "BY", "ORDER", "LIMIT",
        "OFFSET", "HAVING", "DISTINCT", "COUNT", "SUM", "AVG", "MIN", "MAX", "CASE", "WHEN",
        "THEN", "ELSE", "END", "PRIMARY", "KEY", "FOREIGN", "REFERENCES", "UNIQUE"
    ]
}
