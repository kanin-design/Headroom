import Darwin

/// A big table for one piece of work, with one plain value per node. Mapped, so all of it goes back the moment the work is
/// done, where the heap would hold on to it.
final class Mapped<T> {
    let base: UnsafeMutablePointer<T>
    let count: Int

    /// Starts out as all zeros.
    init(count: Int) {
        self.count = max(count, 1)
        base = vmAlloc(T.self, self.count)
    }

    convenience init(repeating value: T, count: Int) {
        self.init(count: count)
        base.initialize(repeating: value, count: self.count)
    }

    deinit { vmFree(base, count) }

    @inline(__always) subscript(at: Int) -> T {
        get { base[at] }
        set { base[at] = newValue }
    }

    func bytes(_ items: Int? = nil) -> UnsafeRawBufferPointer {
        UnsafeRawBufferPointer(start: base, count: (items ?? count) * MemoryLayout<T>.stride)
    }
}

func vmAlloc<T>(_ type: T.Type, _ capacity: Int) -> UnsafeMutablePointer<T> {
    let bytes = capacity * MemoryLayout<T>.stride
    guard let p = mmap(nil, bytes, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | MAP_NORESERVE, -1, 0),
        p != UnsafeMutableRawPointer(bitPattern: -1)
    else { fatalError("out of address space") }
    return p.bindMemory(to: T.self, capacity: capacity)
}

func vmFree<T>(_ p: UnsafeMutablePointer<T>, _ capacity: Int) {
    munmap(UnsafeMutableRawPointer(p), capacity * MemoryLayout<T>.stride)
}

/// Both buffers are independent, page-aligned, private mappings from vmAlloc. A snapshot of a finished
/// tree can share whole pages until one side changes. Never copy bytes beyond the requested records,
/// since an edit can append a new node to the destination. Small tables use a plain copy.
func copyMappedPages<T: BitwiseCopyable>(from source: UnsafePointer<T>, to target: UnsafeMutablePointer<T>, count: Int) {
    let bytes = count * MemoryLayout<T>.stride
    guard bytes > 0 else { return }
    let page = Int(getpagesize())
    let whole = bytes - bytes % page
    if whole >= 4 * page, vm_copy(mach_task_self_, UInt(bitPattern: source), UInt(whole), UInt(bitPattern: target)) == KERN_SUCCESS {
        if whole < bytes { memcpy(UnsafeMutableRawPointer(target) + whole, UnsafeRawPointer(source) + whole, bytes - whole) }
    } else {
        target.update(from: source, count: count)
    }
}
