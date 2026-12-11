//
//  DigestStories.swift
//  NewsFire
//
//  Turns the articles of a digest into stories: exact duplicates are folded, articles the language
//  model has already decided about are grouped by its answer, and the rest by words.
//  The digest uses the result to list the biggest stories and to give the model one line per story.
//

import Foundation

nonisolated struct DigestStory: Identifiable, Hashable, Sendable {
    let id          : UUID             // the lead article
    let items       : [DigestItem]     // lead first, then the other distinct articles
    let sourceCount : Int              // distinct feeds, duplicates in other feeds included

    var lead: DigestItem { items[0] }
}

nonisolated struct DigestStoryResult: Sendable {
    /// Stories with at least two articles, the most reported first.
    let stories : [DigestStory]
    /// One article per story or single article, in the original order (newest first).
    let entries : [DigestItem]
    /// Number of sources by lead article, only for stories reported by more than one source.
    let sources : [UUID: Int]
}

nonisolated enum DigestStories {

    /// `items` must be sorted newest first. `decided` maps article ids to story ids from the language model.
    static func build(items: [DigestItem], decided: [UUID: UUID]) -> DigestStoryResult {
        var inputs: [StoryInput] = []
        for item in items {
            inputs.append(StoryInput(id: item.id, feedID: item.feedID, title: item.title,
                                     summary: item.snippet, date: item.published, link: item.link))
        }

        // 1. Exact duplicates.
        let duplicateMap: [UUID: [UUID]] = DuplicateFinder.find(inputs)
        var duplicateIDs: Set<UUID> = Set<UUID>()
        for ids in duplicateMap.values { duplicateIDs.formUnion(ids) }

        var byID: [UUID: DigestItem] = [:]
        for item in items { byID[item.id] = item }

        var distinct: [DigestItem] = []
        for item in items where !duplicateIDs.contains(item.id) { distinct.append(item) }

        // 2. Articles the model has decided about, grouped by its story ids; the rest by words.
        var groups    : [[UUID]]              = []
        var decidedBy : [UUID: [DigestItem]]  = [:]
        var undecided : [DigestItem]          = []

        for item in distinct {
            if let story = decided[item.id] { decidedBy[story, default: []].append(item) }
            else                            { undecided.append(item) }
        }
        for members in decidedBy.values where members.count > 1 {
            var ids: [UUID] = []
            for member in members { ids.append(member.id) }
            groups.append(ids)
        }

        var wordInputs: [StoryInput] = []
        for item in undecided.prefix(StoryClusterer.maxInputs) {
            wordInputs.append(StoryInput(id: item.id, feedID: item.feedID, title: item.title,
                                         summary: item.snippet, date: item.published, link: item.link))
        }
        for story in StoryClusterer.cluster(wordInputs) {
            groups.append([story.leadID] + story.memberIDs)
        }

        // 3. Build the stories. Every group is in newest-first order, because `distinct` is.
        var stories   : [DigestStory] = []
        var hidden: Set<UUID> = Set<UUID>()
        var sourceMap : [UUID: Int]   = [:]

        for ids in groups {
            var members: [DigestItem] = []
            var feeds: Set<UUID> = Set<UUID>()
            for id in ids {
                guard let item = byID[id] else { continue }
                members.append(item)
                feeds.insert(item.feedID)
                for copyID in duplicateMap[id] ?? [] {
                    if let copy = byID[copyID] { feeds.insert(copy.feedID) }
                }
            }
            guard members.count > 1 else { continue }

            let story: DigestStory = DigestStory(id: members[0].id, items: members, sourceCount: max(feeds.count, 1))
            stories.append(story)
            sourceMap[story.id] = story.sourceCount
            for member in members.dropFirst() { hidden.insert(member.id) }
        }

        stories.sort { (lhs: DigestStory, rhs: DigestStory) -> Bool in
            if lhs.sourceCount != rhs.sourceCount { return lhs.sourceCount > rhs.sourceCount }
            if lhs.items.count != rhs.items.count { return lhs.items.count > rhs.items.count }
            return (lhs.lead.published ?? .distantPast) > (rhs.lead.published ?? .distantPast)
        }

        var entries: [DigestItem] = []
        for item in distinct where !hidden.contains(item.id) { entries.append(item) }

        return DigestStoryResult(stories: stories, entries: entries, sources: sourceMap)
    }
}
