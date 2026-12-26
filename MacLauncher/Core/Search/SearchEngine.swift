import Foundation

struct SearchResult: Identifiable, Equatable, Sendable {
    let app: AppEntry
    let score: Double
    let matchedRanges: [Range<String.Index>]

    var id: String { app.id }
}

struct SearchEngine: Sendable {
    private enum MatchTier {
        static let exact: Double = 1000.0
        static let prefix: Double = 850.0
        static let wordPrefixOrAcronym: Double = 720.0
        static let substring: Double = 580.0
        static let fuzzyBase: Double = 320.0
    }

    func search(
        query: String,
        in apps: [AppEntry],
        frecency: FrecencyStore? = nil,
        now: Date = Date(),
        limit: Int = 50
    ) -> [SearchResult] {
        let normalizedQuery = SearchTokenizer.normalize(query)
        guard !normalizedQuery.isEmpty, limit > 0 else { return [] }

        let queryChars = Array(normalizedQuery)
        let queryCount = queryChars.count
        let compactQuery = normalizedQuery.replacingOccurrences(of: " ", with: "")
        let compactQueryChars = Array(compactQuery)
        let compactQueryCount = compactQueryChars.count
        let effectiveFuzzyQuery = compactQueryChars.isEmpty ? queryChars : compactQueryChars
        let scoreLookup = frecency?.scoreLookup(forNormalizedQuery: normalizedQuery, at: now)

        var candidates: [(app: AppEntry, score: Double, matchedPrimary: Bool)] = []
        candidates.reserveCapacity(min(apps.count, 64))

        for app in apps {
            let primaryScore = scoreCandidate(
                normalizedQuery: normalizedQuery,
                queryCount: queryCount,
                compactQuery: compactQuery,
                compactQueryCount: compactQueryCount,
                effectiveFuzzyQuery: effectiveFuzzyQuery,
                targetNormalized: app.primaryNormalized,
                targetNormalizedCount: app.primaryNormalizedCount,
                targetWords: app.primaryWords,
                targetAcronym: app.primaryAcronym,
                targetAcronymCount: app.primaryAcronymCount
            )

            var bestMatchScore = primaryScore
            var matchedPrimary = primaryScore != nil

            if primaryScore == nil || primaryScore! < MatchTier.exact {
                for idx in app.alternateNormalized.indices {
                    if let altScore = scoreCandidate(
                        normalizedQuery: normalizedQuery,
                        queryCount: queryCount,
                        compactQuery: compactQuery,
                        compactQueryCount: compactQueryCount,
                        effectiveFuzzyQuery: effectiveFuzzyQuery,
                        targetNormalized: app.alternateNormalized[idx],
                        targetNormalizedCount: app.alternateNormalizedCounts[idx],
                        targetWords: app.alternateWords[idx],
                        targetAcronym: app.alternateAcronyms[idx],
                        targetAcronymCount: app.alternateAcronymCounts[idx]
                    ) {
                        let weightedAlt = altScore * 0.95
                        if bestMatchScore == nil || weightedAlt > bestMatchScore! {
                            bestMatchScore = weightedAlt
                            matchedPrimary = false
                        }
                    }
                }
            }

            guard var totalScore = bestMatchScore else { continue }

            if let scoreLookup {
                let fScore = scoreLookup.frecencyScore(for: app.appKey)
                if fScore > 0 {
                    totalScore += min(180.0, log2(1.0 + fScore) * 35.0)
                }

                let affinity = scoreLookup.queryAffinityScore(for: app.appKey)
                if affinity > 0 {
                    totalScore += min(320.0, log2(1.0 + affinity) * 110.0)
                }
            }

            candidates.append((app: app, score: totalScore, matchedPrimary: matchedPrimary))
        }

        candidates.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            if lhs.app.displayNameCount != rhs.app.displayNameCount {
                return lhs.app.displayNameCount < rhs.app.displayNameCount
            }
            return lhs.app.displayName.localizedStandardCompare(rhs.app.displayName) == .orderedAscending
        }

        let topSlice = candidates.prefix(limit)
        return topSlice.map { candidate in
            let ranges = candidate.matchedPrimary
                ? highlightRanges(query: normalizedQuery, compactQueryChars: compactQueryChars, in: candidate.app.displayName)
                : []
            return SearchResult(app: candidate.app, score: candidate.score, matchedRanges: ranges)
        }
    }

    private func scoreCandidate(
        normalizedQuery: String,
        queryCount: Int,
        compactQuery: String,
        compactQueryCount: Int,
        effectiveFuzzyQuery: [Character],
        targetNormalized: String,
        targetNormalizedCount: Int,
        targetWords: [String],
        targetAcronym: String,
        targetAcronymCount: Int
    ) -> Double? {
        guard targetNormalizedCount > 0 else { return nil }

        if targetNormalized == normalizedQuery {
            return MatchTier.exact
        }

        if targetNormalized.hasPrefix(normalizedQuery) {
            let ratio = Double(queryCount) / Double(targetNormalizedCount)
            return MatchTier.prefix + (ratio * 50.0)
        }

        // Acronym prefix match (e.g., "vsc" -> "Visual Studio Code")
        if compactQueryCount >= 2, targetAcronymCount >= compactQueryCount,
           targetAcronym.hasPrefix(compactQuery)
        {
            let ratio = Double(compactQueryCount) / Double(targetAcronymCount)
            return MatchTier.wordPrefixOrAcronym + 20.0 + (ratio * 40.0)
        }

        // Word-start prefix match (e.g., "code" -> "Visual Studio Code")
        for (wordIndex, word) in targetWords.enumerated() where word.hasPrefix(normalizedQuery) {
            let ratio = Double(queryCount) / Double(max(word.count, 1))
            let positionPenalty = Double(min(wordIndex, 5)) * 6.0
            return MatchTier.wordPrefixOrAcronym + (ratio * 40.0) - positionPenalty
        }

        // Contiguous substring match
        if queryCount <= targetNormalizedCount, let range = targetNormalized.range(of: normalizedQuery) {
            let offset = targetNormalized.distance(from: targetNormalized.startIndex, to: range.lowerBound)
            let ratio = Double(queryCount) / Double(targetNormalizedCount)
            let positionBonus = max(0.0, 25.0 - Double(offset) * 1.5)
            return MatchTier.substring + positionBonus + (ratio * 25.0)
        }

        // Multi-word or compact fuzzy subsequence match
        return fuzzyScore(query: effectiveFuzzyQuery, target: targetNormalized, targetCount: targetNormalizedCount)
    }

    private func fuzzyScore(query: [Character], target: String, targetCount: Int) -> Double? {
        guard !query.isEmpty, query.count <= targetCount else { return nil }

        var qIndex = 0
        var consecutive = 0
        var lastMatchIndex = -1
        var bonus: Double = 0
        var penalty: Double = 0
        var tIndex = 0
        var previousChar: Character?

        for ch in target {
            if ch == query[qIndex] {
                let isWordStart = tIndex == 0 || previousChar == " " || previousChar == "-" || previousChar == "_"
                if isWordStart {
                    bonus += 18.0
                }
                if lastMatchIndex != -1 {
                    if tIndex == lastMatchIndex + 1 {
                        consecutive += 1
                        bonus += Double(consecutive) * 10.0
                    } else {
                        consecutive = 0
                        penalty += Double(tIndex - lastMatchIndex - 1) * 2.5
                    }
                } else {
                    penalty += Double(tIndex) * 1.0
                }

                lastMatchIndex = tIndex
                qIndex += 1
                if qIndex == query.count {
                    break
                }
            }
            previousChar = ch
            tIndex += 1
        }

        guard qIndex == query.count else { return nil }
        let ratio = Double(query.count) / Double(max(targetCount, 1))
        let raw = MatchTier.fuzzyBase + bonus + (ratio * 40.0) - penalty
        return max(100.0, min(MatchTier.substring - 20.0, raw))
    }

    private func highlightRanges(
        query: String,
        compactQueryChars: [Character],
        in displayName: String
    ) -> [Range<String.Index>] {
        let compareOptions: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]
        if let directRange = displayName.range(of: query, options: compareOptions, locale: .current) {
            return [directRange]
        }

        guard !compactQueryChars.isEmpty else { return [] }

        var ranges: [Range<String.Index>] = []
        var qIndex = 0
        var idx = displayName.startIndex

        while idx < displayName.endIndex && qIndex < compactQueryChars.count {
            let nextIdx = displayName.index(after: idx)
            let ch = displayName[idx]
            if !ch.isWhitespace {
                let foldedFirst: Character?
                if let ascii = ch.asciiValue {
                    foldedFirst = (ascii >= 65 && ascii <= 90) ? Character(UnicodeScalar(ascii + 32)) : ch
                } else {
                    foldedFirst = SearchTokenizer.normalize(String(ch)).first
                }
                if foldedFirst == compactQueryChars[qIndex] {
                    if let last = ranges.last, last.upperBound == idx {
                        ranges[ranges.count - 1] = last.lowerBound..<nextIdx
                    } else {
                        ranges.append(idx..<nextIdx)
                    }
                    qIndex += 1
                }
            }
            idx = nextIdx
        }

        return qIndex == compactQueryChars.count ? ranges : []
    }
}
