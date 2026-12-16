import Foundation

extension AppModel {
    func watchMemoryPressure() {
        guard memoryWatch == nil else { return }
        let watch = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        watch.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.releaseUnusedMemory() } }
        memoryWatch = watch
        watch.resume()
    }

    /// Keep the map, search, user's choices and any work on screen. Discard only things that can be rebuilt.
    func releaseUnusedMemory() {
        memoryWasShort = true
        pairWork.readyPairTask?.cancel()
        pairWork.readyPair = nil
        mapWork.nameCache = [:]
        tree?.discardLinkIndex()
        bareTree?.discardLinkIndex()
        if !isCleaning, mode != .freeUp || view != .copies {
            clearCopies()
            copyColours = [:]
        }
        // Completed searches have already handed their results to the save queue. Any later search can
        // read the cache lazily. A reader still in progress continues with its own instance.
        if !copiesReading { duplicateMemory = DuplicateMemory() }
    }
}
