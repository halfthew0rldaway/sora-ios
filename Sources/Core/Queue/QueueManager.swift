import Foundation

/// Pure, deterministic Queue State Machine for Sora 2.0 iOS.
///
/// Key Guarantee:
/// - Manually queued items (`isUserQueued == true`) are NEVER destroyed when the user
///   picks a different song from the library or when a background library sync updates tracks.
/// - `queue[currentIndex]` is always the active song.
enum QueueManager {

    private static var counterLock = NSLock()
    private static var instanceCounter: UInt64 = 0

    static func nextInstanceId() -> String {
        counterLock.lock()
        instanceCounter &+= 1
        let count = instanceCounter
        counterLock.unlock()
        return "qi_\(count)_\(DispatchTime.now().uptimeNanoseconds)"
    }

    private static func prepareItems(_ tracks: [TrackModel]) -> [QueueItem] {
        tracks.enumerated().map { idx, track in
            QueueItem(
                instanceId: nextInstanceId(),
                track: track,
                isUserQueued: false,
                origIndex: idx
            )
        }
    }

    private static func clampIndex(_ index: Int, size: Int) -> Int {
        guard size > 0 else { return 0 }
        return min(max(index, 0), size - 1)
    }

    static func setQueue(
        state: QueueState,
        tracks: [TrackModel],
        startIndex: Int = 0,
        preserveUserQueued: Bool = false
    ) -> QueueState {
        var next = state
        guard !tracks.isEmpty else {
            next.originalQueue = []
            next.queue = []
            next.currentIndex = 0
            return next
        }

        let existingUserQueued: [QueueItem]
        if preserveUserQueued && !state.queue.isEmpty && state.currentIndex + 1 < state.queue.count {
            let validPaths = Set(tracks.map(\.filePath))
            existingUserQueued = state.queue[(state.currentIndex + 1)...].filter {
                $0.isUserQueued && (validPaths.contains($0.track.filePath) || $0.track.filePath.isEmpty)
            }
        } else {
            existingUserQueued = []
        }

        let prepared = prepareItems(tracks)
        let safeIdx = clampIndex(startIndex, size: prepared.count)

        if existingUserQueued.isEmpty {
            next.originalQueue = tracks
            next.queue = prepared
            next.currentIndex = safeIdx
            return next
        }

        var merged: [QueueItem] = []
        merged.reserveCapacity(prepared.count + existingUserQueued.count)
        merged.append(contentsOf: prepared[0...safeIdx])
        merged.append(contentsOf: existingUserQueued)
        if safeIdx + 1 < prepared.count {
            merged.append(contentsOf: prepared[(safeIdx + 1)...])
        }

        next.originalQueue = tracks
        next.queue = merged
        next.currentIndex = safeIdx
        return next
    }

    static func playSongFromContext(
        state: QueueState,
        song: TrackModel,
        contextTracks: [TrackModel]
    ) -> QueueState {
        guard !contextTracks.isEmpty else { return state }

        let preservedUserQueued: [QueueItem]
        if !state.queue.isEmpty {
            let dropCount = min(state.currentIndex + 1, state.queue.count)
            preservedUserQueued = state.queue[dropCount...].filter { $0.isUserQueued }
        } else {
            preservedUserQueued = []
        }

        let preparedContext = prepareItems(contextTracks)
        let pickedIndex = preparedContext.firstIndex(where: { $0.track.id == song.id }) ?? 0
        let pickedItem = preparedContext[pickedIndex]

        var next = state
        next.originalQueue = contextTracks

        if state.shuffleMode == .on {
            var others = preparedContext.enumerated().compactMap { i, item in
                i == pickedIndex ? nil : item
            }
            others.shuffle()
            var newQueue: [QueueItem] = []
            newQueue.reserveCapacity(1 + preservedUserQueued.count + others.count)
            newQueue.append(pickedItem)
            newQueue.append(contentsOf: preservedUserQueued)
            newQueue.append(contentsOf: others)
            next.queue = newQueue
            next.currentIndex = 0
        } else {
            var newQueue: [QueueItem] = []
            newQueue.reserveCapacity(preparedContext.count + preservedUserQueued.count)
            newQueue.append(contentsOf: preparedContext[0...pickedIndex])
            newQueue.append(contentsOf: preservedUserQueued)
            if pickedIndex + 1 < preparedContext.count {
                newQueue.append(contentsOf: preparedContext[(pickedIndex + 1)...])
            }
            next.queue = newQueue
            next.currentIndex = pickedIndex
        }
        return next
    }

    static func playNext(state: QueueState, song: TrackModel) -> QueueState {
        let newItem = QueueItem(
            instanceId: nextInstanceId(),
            track: song,
            isUserQueued: true,
            origIndex: -1
        )
        var next = state
        if state.queue.isEmpty {
            next.originalQueue = [song]
            next.queue = [newItem]
            next.currentIndex = 0
            return next
        }
        let insertAt = min(state.currentIndex + 1, state.queue.count)
        var updated = state.queue
        updated.insert(newItem, at: insertAt)
        next.queue = updated
        return next
    }

    static func addToQueue(state: QueueState, song: TrackModel) -> QueueState {
        let newItem = QueueItem(
            instanceId: nextInstanceId(),
            track: song,
            isUserQueued: true,
            origIndex: -1
        )
        var next = state
        if state.queue.isEmpty {
            next.originalQueue = [song]
            next.queue = [newItem]
            next.currentIndex = 0
            return next
        }
        var insertAt = min(state.currentIndex + 1, state.queue.count)
        while insertAt < state.queue.count && state.queue[insertAt].isUserQueued {
            insertAt += 1
        }
        var updated = state.queue
        updated.insert(newItem, at: insertAt)
        next.queue = updated
        return next
    }

    static func removeItem(state: QueueState, index: Int) -> QueueState {
        guard state.queue.indices.contains(index) else { return state }
        var updated = state.queue
        updated.remove(at: index)
        var next = state
        if updated.isEmpty {
            next.queue = []
            next.currentIndex = 0
            return next
        }
        let newIndex: Int
        if index < state.currentIndex {
            newIndex = state.currentIndex - 1
        } else if index == state.currentIndex {
            newIndex = min(state.currentIndex, updated.count - 1)
        } else {
            newIndex = state.currentIndex
        }
        next.queue = updated
        next.currentIndex = clampIndex(newIndex, size: updated.count)
        return next
    }

    static func clearUserQueue(state: QueueState) -> QueueState {
        guard !state.queue.isEmpty else { return state }
        let splitIdx = min(state.currentIndex + 1, state.queue.count)
        let keptHead = Array(state.queue[..<splitIdx])
        let keptTail = state.queue[splitIdx...].filter { !$0.isUserQueued }
        var next = state
        next.queue = keptHead + keptTail
        return next
    }

    static func moveItem(state: QueueState, from fromIndex: Int, to toIndex: Int) -> QueueState {
        guard state.queue.indices.contains(fromIndex),
              state.queue.indices.contains(toIndex),
              fromIndex != toIndex else {
            return state
        }
        let currentInstanceId = state.activeItem?.instanceId
        var mutable = state.queue
        let moved = mutable.remove(at: fromIndex)
        mutable.insert(moved, at: toIndex)

        var next = state
        next.queue = mutable
        if let cid = currentInstanceId, let newIdx = mutable.firstIndex(where: { $0.instanceId == cid }) {
            next.currentIndex = newIdx
        } else {
            next.currentIndex = clampIndex(state.currentIndex, size: mutable.count)
        }
        return next
    }

    static func toggleShuffle(state: QueueState) -> QueueState {
        var next = state
        guard !state.queue.isEmpty else {
            next.shuffleMode = state.shuffleMode.toggled()
            return next
        }
        let splitIdx = min(state.currentIndex + 1, state.queue.count)
        let playedAndCurrent = Array(state.queue[..<splitIdx])
        let remaining = Array(state.queue[splitIdx...])
        let userItems = remaining.filter { $0.isUserQueued }
        var contextItems = remaining.filter { !$0.isUserQueued }

        if state.shuffleMode == .off {
            contextItems.shuffle()
            next.shuffleMode = .on
            if next.originalQueue.isEmpty {
                next.originalQueue = state.queue.map(\.track)
            }
            next.queue = playedAndCurrent + userItems + contextItems
        } else {
            let activeOrigIdx = (state.activeItem?.origIndex ?? 0) >= 0 ? (state.activeItem?.origIndex ?? 0) : 0
            let totalOrig = max(state.originalQueue.count, 1)
            let unshuffled = contextItems.sorted { lhs, rhs in
                let lIdx = max(lhs.origIndex, 0)
                let rIdx = max(rhs.origIndex, 0)
                let lRel = (lIdx - activeOrigIdx + totalOrig) % totalOrig
                let rRel = (rIdx - activeOrigIdx + totalOrig) % totalOrig
                if lRel != rRel { return lRel < rRel }
                return lhs.origIndex < rhs.origIndex
            }
            next.shuffleMode = .off
            next.queue = playedAndCurrent + userItems + unshuffled
        }
        return next
    }

    static func setRepeat(state: QueueState, mode: RepeatMode) -> QueueState {
        var next = state
        next.repeatMode = mode
        return next
    }

    static func setCurrentIndex(state: QueueState, index: Int) -> QueueState {
        guard !state.queue.isEmpty else { return state }
        var next = state
        next.currentIndex = clampIndex(index, size: state.queue.count)
        return next
    }

    static func next(state: QueueState) -> QueueState {
        guard !state.queue.isEmpty else { return state }
        var next = state
        if state.currentIndex < state.queue.count - 1 {
            next.currentIndex = state.currentIndex + 1
            return next
        }
        if state.repeatMode == .all {
            if state.shuffleMode == .on && !state.originalQueue.isEmpty {
                var reshuffled = prepareItems(state.originalQueue)
                reshuffled.shuffle()
                next.queue = reshuffled
                next.currentIndex = 0
                return next
            } else {
                next.currentIndex = 0
                return next
            }
        }
        return state
    }

    static func prev(state: QueueState) -> QueueState {
        guard !state.queue.isEmpty else { return state }
        var next = state
        if state.currentIndex > 0 {
            next.currentIndex = state.currentIndex - 1
            return next
        }
        if state.repeatMode == .all {
            next.currentIndex = state.queue.count - 1
            return next
        }
        return state
    }

    static func patchMetadata(state: QueueState, updatesById: [String: TrackModel]) -> QueueState {
        guard !updatesById.isEmpty else { return state }
        var next = state
        next.originalQueue = state.originalQueue.map { updatesById[$0.id] ?? $0 }
        next.queue = state.queue.map { item in
            if let patched = updatesById[item.track.id] {
                var updated = item
                updated.track = patched
                return updated
            }
            return item
        }
        return next
    }
}
