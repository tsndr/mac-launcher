import Foundation

struct AppEntry: Identifiable, Hashable, Sendable {
    let id: String
    let url: URL
    let bundleIdentifier: String?
    let displayName: String
    let alternateNames: [String]
    let modificationDate: Date
    let parentFolderName: String

    let primaryNormalized: String
    let primaryWords: [String]
    let primaryAcronym: String
    let alternateNormalized: [String]
    let alternateWords: [[String]]
    let alternateAcronyms: [String]

    var appKey: String {
        bundleIdentifier ?? id
    }

    var iconCacheKey: String {
        "\(id)|\(modificationDate.timeIntervalSinceReferenceDate)"
    }

    init(
        id: String,
        url: URL,
        bundleIdentifier: String?,
        displayName: String,
        alternateNames: [String] = [],
        modificationDate: Date = .distantPast
    ) {
        self.id = id
        self.url = url
        self.bundleIdentifier = bundleIdentifier
        self.displayName = displayName
        self.modificationDate = modificationDate
        self.parentFolderName = url.deletingLastPathComponent().lastPathComponent

        let normalizedPrimary = SearchTokenizer.normalize(displayName)
        self.primaryNormalized = normalizedPrimary
        let pWords = SearchTokenizer.words(from: displayName)
        self.primaryWords = pWords
        self.primaryAcronym = String(pWords.compactMap(\.first))

        var uniqueAlternates: [String] = []
        var altNorms: [String] = []
        var altWordsList: [[String]] = []
        var altAcronymsList: [String] = []
        var seenNorms: Set<String> = [normalizedPrimary]

        for alt in alternateNames {
            let trimmed = alt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let norm = SearchTokenizer.normalize(trimmed)
            guard !norm.isEmpty, seenNorms.insert(norm).inserted else { continue }
            uniqueAlternates.append(trimmed)
            altNorms.append(norm)
            let words = SearchTokenizer.words(from: trimmed)
            altWordsList.append(words)
            altAcronymsList.append(String(words.compactMap(\.first)))
        }

        self.alternateNames = uniqueAlternates
        self.alternateNormalized = altNorms
        self.alternateWords = altWordsList
        self.alternateAcronyms = altAcronymsList
    }
}

enum SearchTokenizer {
    static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func words(from text: String) -> [String] {
        var result: [String] = []
        var current = ""
        var previousWasLowercase = false
        var previousWasLetter = false

        for scalar in text.unicodeScalars {
            let isLetter = CharacterSet.letters.contains(scalar)
            let isDigit = CharacterSet.decimalDigits.contains(scalar)

            if !isLetter && !isDigit {
                if !current.isEmpty {
                    result.append(normalize(current))
                    current.removeAll(keepingCapacity: true)
                }
                previousWasLowercase = false
                previousWasLetter = false
                continue
            }

            let isUppercase = CharacterSet.uppercaseLetters.contains(scalar)
            let isLowercase = CharacterSet.lowercaseLetters.contains(scalar)

            // Split on camelCase transitions (e.g., "VisualStudio" -> "visual", "studio")
            if !current.isEmpty && ((previousWasLowercase && isUppercase) || (previousWasLetter && isDigit)) {
                result.append(normalize(current))
                current.removeAll(keepingCapacity: true)
            }

            current.unicodeScalars.append(scalar)
            previousWasLowercase = isLowercase
            previousWasLetter = isLetter
        }

        if !current.isEmpty {
            let norm = normalize(current)
            if !norm.isEmpty {
                result.append(norm)
            }
        }

        return result
    }
}
