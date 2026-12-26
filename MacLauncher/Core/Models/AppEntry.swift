import Foundation

struct AppEntry: Identifiable, Hashable, Sendable {
    let id: String
    let url: URL
    let bundleIdentifier: String?
    let displayName: String
    let alternateNames: [String]
    let modificationDate: Date
    let parentFolderName: String

    let displayNameCount: Int
    let primaryNormalized: String
    let primaryNormalizedCount: Int
    let primaryWords: [String]
    let primaryAcronym: String
    let primaryAcronymCount: Int
    let alternateNormalized: [String]
    let alternateNormalizedCounts: [Int]
    let alternateWords: [[String]]
    let alternateAcronyms: [String]
    let alternateAcronymCounts: [Int]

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
        self.displayNameCount = displayName.count
        self.modificationDate = modificationDate
        self.parentFolderName = url.deletingLastPathComponent().lastPathComponent

        let normalizedPrimary = SearchTokenizer.normalize(displayName)
        self.primaryNormalized = normalizedPrimary
        self.primaryNormalizedCount = normalizedPrimary.count
        let pWords = SearchTokenizer.words(from: displayName)
        self.primaryWords = pWords
        let pAcronym = String(pWords.compactMap(\.first))
        self.primaryAcronym = pAcronym
        self.primaryAcronymCount = pAcronym.count

        var uniqueAlternates: [String] = []
        var altNorms: [String] = []
        var altNormCounts: [Int] = []
        var altWordsList: [[String]] = []
        var altAcronymsList: [String] = []
        var altAcronymCounts: [Int] = []
        var seenNorms: Set<String> = [normalizedPrimary]

        for alt in alternateNames {
            let trimmed = alt.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let norm = SearchTokenizer.normalize(trimmed)
            guard !norm.isEmpty, seenNorms.insert(norm).inserted else { continue }
            uniqueAlternates.append(trimmed)
            altNorms.append(norm)
            altNormCounts.append(norm.count)
            let words = SearchTokenizer.words(from: trimmed)
            altWordsList.append(words)
            let acronym = String(words.compactMap(\.first))
            altAcronymsList.append(acronym)
            altAcronymCounts.append(acronym.count)
        }

        self.alternateNames = uniqueAlternates
        self.alternateNormalized = altNorms
        self.alternateNormalizedCounts = altNormCounts
        self.alternateWords = altWordsList
        self.alternateAcronyms = altAcronymsList
        self.alternateAcronymCounts = altAcronymCounts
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
            let isASCIIDigit = scalar.value >= 48 && scalar.value <= 57
            let props = scalar.properties
            let isLetter = props.isAlphabetic
            let isDigit = isASCIIDigit || props.numericType == .decimal

            if !isLetter && !isDigit {
                if !current.isEmpty {
                    result.append(normalize(current))
                    current.removeAll(keepingCapacity: true)
                }
                previousWasLowercase = false
                previousWasLetter = false
                continue
            }

            let isUppercase = props.isUppercase
            let isLowercase = props.isLowercase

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
