# Callables

The generated `godot.builtins.Callable` exposes four
constructors: `fromClosure`/`fromClosureWithObject` bind one context value and a
Zig handler as a refcounted engine `Callable`; `fromMemberMethod`/
`fromMemberMethodWithObject` call a method on a borrowed target. All forms take
the allocator as an explicit positional argument and copy the context into one
heap box; object forms also borrow an optional engine object target. Typed signal
connections build callables through these constructors, and their handlers are
compile-checked against hand-written `Signal` markers and generated
engine-signal descriptors. See
[signals.md#connect](signals.md#connect).

The constructors are thin aliases on the generated `Callable`: the
implementation is the internal hand-written
[callable.zig](../../src/godot/callable.zig) module, and no policy lives in
generated output. See
[architecture.md#dependency-direction](architecture.md#dependency-direction).

## API

```zig
pub fn fromClosure(
    allocator: std.mem.Allocator,
    context: anytype,
    handler: anytype,
    comptime options: anytype,
) !godot.builtins.Callable

pub fn fromClosureWithObject(
    allocator: std.mem.Allocator,
    context: anytype,
    handler: anytype,
    object: anytype,
    comptime options: anytype,
) !godot.builtins.Callable

pub fn fromMemberMethod(
    allocator: std.mem.Allocator,
    target: anytype,
    comptime method: anytype,
    comptime options: anytype,
) !godot.builtins.Callable

pub fn fromMemberMethodWithObject(
    allocator: std.mem.Allocator,
    target: anytype,
    comptime method: anytype,
    object: anytype,
    comptime options: anytype,
) !godot.builtins.Callable

pub fn MemberContext(comptime TargetPtr: type) type
```

The member constructors take the allocator, the borrowed `target`, the comptime
`method`, an optional borrowed `object` for the object form, and one comptime
`options` struct holding exactly the `fromClosure` callable options. There is no
nested `.callable_options` field and no member spec struct; the field contracts
are on the constructors in [callable.zig](../../src/godot/callable.zig).

All forms fail on allocation failure.

```zig
const Ping = struct { count: u32 = 0 };

fn onPing(self: *Ping, value: i32) void {
    self.count += 1;
    _ = value;
}

var callback = try godot.builtins.Callable.fromClosure(
    allocator, Ping{}, onPing, .{ .name = "ping" });
defer callback.deinit();
_ = emitter.connect(godot.builtins.StringName.fromComptimeLatin1("pinged"), callback, .{});
```

## Handler and result

The handler is a normal non-generic function whose first parameter is `*Ctx` or
`*const Ctx`. The context is always boxed; if `Ctx` is itself a pointer, the
handler receives a pointer to that pointer, so wrap pointer state in a struct if
a direct pointer is wanted. Remaining parameters are engine arguments,
call-scoped borrowed through the call-surface argument rule shared with methods:
direct types cross as borrowed views, converters need `.from_borrowed` or a
borrow-like engine without `.cleanup`, and owning converters such as `Ref(T)` are
compile errors. The call adapters enforce the rule and word the diagnostic for
this surface. Object pointer arguments must be optional.

Results use the shared method policy
([classdb.md#result-ownership](classdb.md#result-ownership)): absent or `null`
`.result` requires `void` or `MethodResult(T)`; `.take`/`.borrow` require a plain
non-void return. Raw object-pointer results only borrow. The return slot may
already own a payload; the adapter releases it before writing the result.
`Callable.getArgumentCount()` is the receiver-excluded arity; it is reported, but
neither the engine nor `Object.connect` validates it, so arity/type mismatches
surface at call time. The typed signal connect forms (`Signal` markers and
generated engine signal descriptors) are the exception: they compile-check the
handler against the declared signal types.

A custom `.is_valid` hook is not a handler: it takes `fn (*const Ctx) bool` and
only answers engine validity queries (see [Options](#options)).

## Member methods

`fromMemberMethod`/`fromMemberMethodWithObject` adapt a method instead of a
free handler. They box a `MemberContext(TargetPtr)` that stores the borrowed
target pointer, and the method's receiver slot receives that target on every
call:

- The positional `target` must be a single-item pointer (`*T` or `*const T`).
  The method's first parameter must be `*T` or `*const T` for the same instance
  type and be coercible from the target: a mutable target accepts either
  receiver, a const target only `*const T`.
- Parameters after the receiver are engine arguments under the same call-scoped
  borrowed rule as closures. Results use the same shared policy; the default
  `MethodResult(T)` wrapper is the common form for member methods that return
  values.
- The comptime options are the `fromClosure` callable options, with hooks typed
  against the box: `.cleanup fn (*MemberContext(T)) void`,
  `.hash fn (*const MemberContext(T)) u32`, `.equal fn (*const MemberContext(T),
  *const MemberContext(T)) bool`, and an `.is_valid` custom hook
  `fn (*const MemberContext(T)) bool`. The context's `.instance` field is the
  target pointer; `.result`, `.name`, and the other callable options work as for
  closures.
- The target is borrowed: the box stores the pointer, the caller owns the
  target's lifetime, and no automatic cleanup runs on it. `.cleanup` is opt-in
  and runs on the boxed `MemberContext`, e.g. to count the release; it must not
  free a target it does not own.

```zig
fn memberAdd(self: *Counter, value: i32) i32 {
    self.calls += value;
    return self.calls;
}

var callback = try godot.builtins.Callable.fromMemberMethod(
    allocator,
    &counter,
    memberAdd,
    .{ .result = .take, .name = "add" },
);
defer callback.deinit();

var bound = try godot.builtins.Callable.fromMemberMethodWithObject(
    allocator,
    &counter,
    memberAdd,
    engine_object,
    .{ .result = .take, .is_valid = .object_scoped },
);
defer bound.deinit();
```

## Options

| Option | Value | Contract |
|---|---|---|
| `.result` | `.take`, `.borrow`, or `null` | Shared result policy. |
| `.cleanup` | `fn (*Ctx) void` | Runs once before the box is freed. |
| `.hash` | `fn (*const Ctx) u32` | Custom identity with `.equal`; cached at creation. |
| `.equal` | `fn (*const Ctx, *const Ctx) bool` | Custom identity; equal contexts must hash equal. |
| `.name` | `[:0]const u8` | Valid UTF-8 debug `to_string` name with no interior NUL (engine `append_utf8` truncates there); defaults to `"Zig callable"`. |
| `.is_valid` | `.object_scoped`, hook, or `null` | Opt-in validity; see [Validity](#validity). |

`Ctx` is the closure context type, or `MemberContext(TargetPtr)` for member
callables; the member constructors take these options directly. `.hash` and
`.equal` are all-or-none and scope identity to one entry
typing: closures built with a different handler or options carry a different
entry token, so they never compare equal even when `.equal` would accept them.
With them, `less_than_func` orders by entry token, then cached hash (there is no
`.less` option); without them, identity is the engine pointer pair and separately
created callables never compare equal. There is no `.auto` option and no
automatic context cleanup.

## Validity

`Callable.isValid()` is opt-in. With no `.is_valid` (or `.is_valid = null`),
`is_valid_func` stays null: the engine treats the callable as valid, and an
object id alone never gates a call, so a custom policy needs a hook.

- `.is_valid = .object_scoped` reports the callable invalid once the bound
  object's instance id stops resolving. Only the object forms
  (`fromClosureWithObject`, `fromMemberMethodWithObject`) accept it; the
  object-less forms reject it at compile time because object liveness needs a
  bound object. With this option the constructor requires a runtime non-null
  object and otherwise returns `error.ObjectRequired` before allocating.
- `.is_valid = hook` installs a `fn (*const Ctx) bool` hook that owns validity
  entirely: no object check runs, even when the object form bound an object, and
  the member hook receives the boxed `MemberContext`. The hook reads the boxed
  context like `.hash`/`.equal` and runs on the caller/emitter thread at engine
  query time.

## Ownership

A closure context (or a member callable's `MemberContext`) is copied into one box
allocated with `allocator`. The last engine copy (possibly on another thread)
runs `.cleanup` (if any), then destroys the box with the same allocator, so
`allocator` must support that free. The constructor returns one owned reference;
`.deinit()` releases it.

`Object.connect` copies the callable, so keep the callable (or an equal
custom-identity one) for `disconnect`. The typed signal connect forms own their
connection reference instead: `connect` retains a copy (the caller still owns and
deinits the passed handle), `connectOwned` transfers an owned handle (never
deinit it after the call), and the typed `connectClosure`/
`connectMemberFunction`/`connectMemberFunctionWithObject` forms create and
transfer their callable. Context pointers must outlive calls. Canonical:
[signals.md#connect](signals.md#connect).

The generated `Callable` is a plain engine handle: assigning or passing it copies
the bytes without retaining the engine reference, so a raw copy is not a second
owned handle. For another owned handle use `Callable.fromCallable` (the engine
copy constructor); release each owned handle with `.deinit()` exactly once.

## Object binding

`object` is `null` or a borrowed engine class pointer: `*C`, `*const C`, `?*C`,
or `?*const C` where `C` is an opaque engine class inheriting `Object`.
Extension-class pointers are rejected; pass the engine base. It is the parameter
after `context` or `method` in the object forms. The callable reads
`C.getInstanceId()` directly, never retains the object, and hands the id to the
engine as the callable's object target, so `get_object`/`get_object_id` and
connection tracking see it. Member callables bind the object independently of
`target`: the target supplies the method receiver, the object supplies the
engine callable target. The object id and validity are independent: without
`.is_valid = .object_scoped` the callable stays valid after the object dies, and
a custom hook replaces the object check entirely. A `null` object binds id 0 and
is valid unless a custom hook says otherwise; object-less callables without
`.is_valid` are always valid.

## Hot reload

There is no reload-aware guard: a callable retained across library unload (in a
connection, deferred queue, or `Callable`) is undefined behavior. Disconnect and
release callables before reload; a `reloadable = true` descriptor does not make
this safe.

## Limitations

- Typed connect covers hand-written `Signal` markers and generated engine-class
  signals (`Node.Renamed`): both are the same unified `signal.Signal` descriptor,
  so they share marker identity, typed emit, handler checks, and the erased
  `Connection` handle. Registration discovery only scans extension classes, so
  marker identity does not register generated engine signals, and an opaque
  callable connected with `connect` is still not signature-checked. Details:
  [signals.md#connect](signals.md#connect).
- `call_func` runs on the caller/emitter thread; a shared context needs user
  synchronization.
- The context is always a runtime value boxed by the constructor; no
  compile-time payload form exists.
