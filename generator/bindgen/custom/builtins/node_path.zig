// @section artifact fromComptimeLatin1
/// Creates a NodePath from a comptime Latin-1 encoded C string.
///
/// The result is cached for the lifetime of the process. NodePath copies the
/// parsed contents, so the temporary String is deinitialized immediately and
/// only the NodePath cache survives. Cached values must not be deinitialized.
/// First initialization is thread-safe; concurrent callers wait for the winner.
pub fn fromComptimeLatin1(dispatcher: anytype, comptime str: [:0]const u8) NodePath {
    const NP = struct {
        const key = str;
        var value: NodePath = undefined;
        var state: std.atomic.Value(u8) = .init(0); // 0 uninitialized, 1 initializing, 2 ready
    };

    if (NP.state.load(.acquire) == 2) return NP.value;

    if (NP.state.cmpxchgStrong(0, 1, .acquire, .acquire) == null) {
        if (str.len == 0) {
            NP.value = NodePath.init(dispatcher);
        } else {
            var path = String.fromLatin1(dispatcher, str);
            defer path.deinit(dispatcher);
            NP.value = NodePath.fromString(dispatcher, path);
        }
        NP.state.store(2, .release);
    } else {
        while (NP.state.load(.acquire) != 2) std.atomic.spinLoopHint();
    }

    return NP.value;
}
// @section_end artifact fromComptimeLatin1
