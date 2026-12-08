//! Custom callables: boxed closure contexts and member-method targets behind
//! the engine's `CallableCustom` callbacks. See docs/callables.md.

const default_name: [:0]const u8 = "Zig callable";

/// Creates an object-less closure.
///
/// `context` is copied into the callable box as `Ctx`. `handler` is a
/// non-generic function whose first parameter is `*Ctx` or `*const Ctx` and
/// whose remaining parameters are call-scoped engine arguments.
///
/// `options` fields:
/// - `.result`: `.take`, `.borrow`, or `null`
/// - `.cleanup`: `fn (*Ctx) void`
/// - `.hash`: `fn (*const Ctx) u32`; set with `.equal`
/// - `.equal`: `fn (*const Ctx, *const Ctx) bool`; set with `.hash`
/// - `.name`: `[:0]const u8` valid UTF-8 with no interior NUL
/// - `.is_valid`: `null`, `.object_scoped` (object form only), or
///   `fn (*const Ctx) bool`
///
/// See docs/callables.md.
pub fn fromClosure(
    allocator: std.mem.Allocator,
    context: anytype,
    handler: anytype,
    comptime options: anytype,
) !builtins.Callable {
    comptime validateObjectlessValidity(@TypeOf(context), options, "fromClosureWithObject");
    return fromClosureWithObject(allocator, context, handler, null, options);
}

/// Creates a closure bound to an optional borrowed engine object target.
///
/// `object` is `null` or an engine class instance pointer (`*C`, `*const C`,
/// `?*C`, or `?*const C` where `C` inherits `Object`); extension instance
/// pointers are rejected. `context`, `handler`, and `options` are the same as
/// `fromClosure`; `.is_valid=.object_scoped` is allowed here. See docs/callables.md.
pub fn fromClosureWithObject(
    allocator: std.mem.Allocator,
    context: anytype,
    handler: anytype,
    object: anytype,
    comptime options: anytype,
) !builtins.Callable {
    const Ctx = @TypeOf(context);
    const Entry = ClosureEntry(Ctx, handler, options);
    return createBoundCallable(
        Ctx,
        Entry,
        allocator,
        context,
        object,
        makeCallFunc(Payload(Ctx), Entry, .closure),
    );
}

/// Creates an object-less callable that calls `method` on the borrowed `target`.
///
/// `target` is a single-item instance pointer (`*T` or `*const T`), and `method`
/// is a non-generic function whose first parameter is the target receiver.
/// `options` are the `fromClosure` callable options with
/// `Ctx = MemberContext(@TypeOf(target))`; `.is_valid=.object_scoped` requires
/// `fromMemberMethodWithObject`. See docs/callables.md.
pub fn fromMemberMethod(
    allocator: std.mem.Allocator,
    target: anytype,
    comptime method: anytype,
    comptime options: anytype,
) !builtins.Callable {
    comptime validateObjectlessValidity(
        MemberContext(@TypeOf(target)),
        options,
        "fromMemberMethodWithObject",
    );
    return fromMemberMethodImpl(allocator, target, method, null, options);
}

/// Creates a callable that calls `method` on `target` and binds the borrowed
/// engine `object` as the callable's object target.
///
/// `object` is `null` or an engine class instance pointer (`*C`, `*const C`,
/// `?*C`, or `?*const C` where `C` inherits `Object`); extension instance
/// pointers are rejected. The remaining parameters are the same as
/// `fromMemberMethod`; `.is_valid=.object_scoped` is allowed here. See
/// docs/callables.md.
pub fn fromMemberMethodWithObject(
    allocator: std.mem.Allocator,
    target: anytype,
    comptime method: anytype,
    object: anytype,
    comptime options: anytype,
) !builtins.Callable {
    return fromMemberMethodImpl(allocator, target, method, object, options);
}

fn fromMemberMethodImpl(
    allocator: std.mem.Allocator,
    target: anytype,
    comptime method: anytype,
    object: anytype,
    comptime options: anytype,
) !builtins.Callable {
    const TargetPtr = @TypeOf(target);
    const Context = MemberContext(TargetPtr);
    const Entry = MemberEntry(TargetPtr, method, options);
    return createBoundCallable(
        Context,
        Entry,
        allocator,
        Context{ .instance = target },
        object,
        makeCallFunc(Payload(Context), Entry, .member),
    );
}

/// Boxed context of a member-method callable; the borrowed target's lifetime is
/// the caller's responsibility.
pub fn MemberContext(comptime TargetPtr: type) type {
    return struct {
        instance: TargetPtr,
    };
}

/// Payload behind one custom callable: the boxed `Context` and the engine-facing
/// identity and lifecycle callbacks.
fn Payload(comptime Context: type) type {
    return struct {
        context: Context,
        /// Per-typing tag for equal/less; the engine token is the library identity.
        entry_token: *anyopaque,
        object_id: interface.ObjectInstanceID,
        name: [:0]const u8,
        hash: u32,
        cleanup: ?*const fn (*Context) void,
        equal: ?*const fn (*const Context, *const Context) bool,
    };
}

/// Allocation record for one callable: the payload and the allocator that frees
/// it.
fn Box(comptime PayloadT: type) type {
    return struct {
        payload: PayloadT,
        allocator: std.mem.Allocator,
    };
}

fn makePayload(
    comptime Context: type,
    comptime Entry: type,
    context: Context,
    object_id: interface.ObjectInstanceID,
) Payload(Context) {
    return .{
        .context = context,
        .entry_token = entryToken(Context, Entry),
        .object_id = object_id,
        .name = Entry.name,
        .hash = 0,
        .cleanup = Entry.cleanup,
        .equal = Entry.equal,
    };
}

/// Creates a callable bound to `object`. `.object_scoped` validity needs a
/// resolved object, so that check runs before the heap allocation.
fn createBoundCallable(
    comptime Context: type,
    comptime Entry: type,
    allocator: std.mem.Allocator,
    context: Context,
    object: anytype,
    comptime call_func: interface.CallableCustomCall,
) !builtins.Callable {
    const object_id = objectInstanceId(object);
    if (Entry.is_valid_mode == .object_scoped and object_id == 0) return error.ObjectRequired;
    return createBoxedCallable(Context, Entry, allocator, context, object_id, call_func);
}

/// Allocates the heap box for `context` and creates the engine callable around
/// it; `call_func` is the entry-specific call adapter.
fn createBoxedCallable(
    comptime Context: type,
    comptime Entry: type,
    allocator: std.mem.Allocator,
    context: Context,
    object_id: interface.ObjectInstanceID,
    comptime call_func: interface.CallableCustomCall,
) !builtins.Callable {
    const PayloadT = Payload(Context);
    const allocation = try allocator.create(Box(PayloadT));
    allocation.* = .{
        .payload = makePayload(Context, Entry, context, object_id),
        .allocator = allocator,
    };
    // The engine caches the hash once, inside `callable_custom_create2`.
    if (comptime Entry.has_identity) allocation.payload.hash = Entry.hash.?(&allocation.payload.context);
    return createCallable(PayloadT, Entry, call_func, &allocation.payload);
}

fn createCallable(
    comptime PayloadT: type,
    comptime Entry: type,
    comptime call_func: interface.CallableCustomCall,
    payload: *PayloadT,
) builtins.Callable {
    var callable: builtins.Callable = undefined;
    var info: interface.CallableCustomInfo2 = .{
        .callable_userdata = @ptrCast(payload),
        // Engine library identity for `callable_custom_get_userdata`; the
        // per-typing tag is payload-only.
        .token = dispatcher.default().library,
        .object_id = payload.object_id,
        .call_func = call_func,
        .is_valid_func = makeIsValidFunc(PayloadT, Entry),
        .free_func = makeFreeFunc(PayloadT),
        .hash_func = if (comptime Entry.has_identity) makeHashFunc(PayloadT) else null,
        .equal_func = if (comptime Entry.has_identity) makeEqualFunc(PayloadT) else null,
        .less_than_func = if (comptime Entry.has_identity) makeLessFunc(PayloadT) else null,
        .to_string_func = makeToStringFunc(PayloadT),
        .get_argument_count_func = makeArgumentCountFunc(Entry),
    };
    dispatcher.dispatch(.callable_custom_create2, .{
        @as(interface.UninitializedTypePtr, @ptrCast(&callable)),
        &info,
    });
    return callable;
}

/// Per-typing token address; the full typing keeps instantiations from merging.
fn EntryToken(comptime Context: type, comptime Entry: type) type {
    return struct {
        pub const ContextType = Context;
        pub const EntryType = Entry;
        var value: u8 = 0;
    };
}

fn entryToken(comptime Context: type, comptime Entry: type) *anyopaque {
    return @ptrCast(&EntryToken(Context, Entry).value);
}

fn payloadOf(comptime PayloadT: type, userdata: ?*anyopaque) ?*PayloadT {
    const raw = userdata orelse return null;
    return @ptrCast(@alignCast(raw));
}

/// Reads the target engine object's instance id; `null` reports 0.
fn objectInstanceId(object: anytype) interface.ObjectInstanceID {
    const T = @TypeOf(object);
    if (comptime T == @TypeOf(null)) return 0;
    const target = comptime reflect.objectTarget(T) orelse @compileError(objectRejection(T));
    if (comptime target.kind == .extension) @compileError(
        "Callable object must be an engine object pointer, not extension class '" ++
            @typeName(target.class) ++ "' pointer '" ++ @typeName(T) ++
            "'; pass the extension's engine base pointer instead.",
    );
    if (comptime !@hasDecl(target.class, "getInstanceId")) @compileError(
        "Callable object class '" ++ @typeName(target.class) ++
            "' has no 'getInstanceId' declaration; engine object classes re-declare inherited Object methods.",
    );

    const instance = reflect.nonNullObjectPointerConst(target.class, target, object) orelse return 0;
    return instance.getInstanceId();
}

/// Names the missing `Object` inheritance when `object` is a pointer to a type
/// declaration.
fn objectRejection(comptime T: type) []const u8 {
    if (comptime reflect.pointerChild(T)) |Class| {
        const info = @typeInfo(Class);
        const is_declaration = info == .@"opaque" or info == .@"struct";
        if (is_declaration and !reflect.inheritsFrom(Class, classes.core.Object)) {
            return "Callable object class '" ++ @typeName(Class) ++
                "' does not inherit 'Object'; expected null or an engine object pointer.";
        }
    }
    return "Callable object must be null or an engine object pointer ('*C', '*const C', " ++
        "'?*C', '?*const C' where C is an opaque engine class inheriting Object); found: '" ++
        @typeName(T) ++ "'.";
}

/// Option-derived entry metadata shared by closure and member entries.
fn OptionsEntry(comptime Context: type, comptime options: anytype) type {
    validateOptions(Context, options);
    return struct {
        /// Custom identity: `.hash`/`.equal` are configured together.
        pub const has_identity = @hasField(@TypeOf(options), "hash");
        pub const name = optionName(options);
        pub const cleanup = optionCleanup(Context, options);
        pub const hash = optionHash(Context, options);
        pub const equal = optionEqual(Context, options);
        /// How the engine decides this callable is valid; see `makeIsValidFunc`.
        pub const is_valid_mode = optionValidityMode(options);
        /// The user validity hook for `.is_valid = fn (*const Ctx) bool`, if any.
        pub const valid_fn = optionValidFn(Context, options);
    };
}

/// Result policy shared by closure and member entries: `label` names the
/// surface in diagnostics and `.result` selects the engine-facing return.
fn ResultEntry(comptime label: []const u8, comptime FnReturn: type, comptime options: anytype) type {
    const result = method_result.resolveResult(
        label,
        FnReturn,
        method_result.parseResultOption(@TypeOf(options), options),
    );
    return struct {
        /// The engine-facing result type selected by `.result`.
        pub const Return = result.Return;
        pub const result_mode = result.mode;
    };
}

fn ClosureEntry(
    comptime Ctx: type,
    comptime handler: anytype,
    comptime options: anytype,
) type {
    const Options = OptionsEntry(Ctx, options);
    const Handler = @TypeOf(handler);
    const fn_info = validateHandler(Ctx, handler);
    const Result = ResultEntry("Callable handler", fn_info.return_type orelse void, options);
    return struct {
        pub const implementation = handler;
        pub const Fn = Handler;
        pub const Return = Result.Return;
        pub const result_mode = Result.result_mode;
        /// Engine argument count: handler parameters after the context pointer.
        pub const argument_count = @typeInfo(Handler).@"fn".param_types.len - 1;
        pub const has_identity = Options.has_identity;
        pub const name = Options.name;
        pub const cleanup = Options.cleanup;
        pub const hash = Options.hash;
        pub const equal = Options.equal;
        pub const is_valid_mode = Options.is_valid_mode;
        pub const valid_fn = Options.valid_fn;
    };
}

/// Entry for a callable that calls `method` on `TargetPtr`; the method signature
/// supplies the engine arguments and result, and its receiver slot holds the
/// `MemberContext` instance.
fn MemberEntry(
    comptime TargetPtr: type,
    comptime method: anytype,
    comptime options: anytype,
) type {
    const Context = MemberContext(TargetPtr);
    const Options = OptionsEntry(Context, options);
    const Method = @TypeOf(method);
    const fn_info = validateMemberMethod(TargetPtr, method);
    const Result = ResultEntry("Callable member method", fn_info.return_type orelse void, options);
    return struct {
        pub const implementation = method;
        pub const Fn = Method;
        pub const Return = Result.Return;
        pub const result_mode = Result.result_mode;
        /// Engine argument count: method parameters after the receiver.
        pub const argument_count = fn_info.param_types.len - 1;
        pub const has_identity = Options.has_identity;
        pub const name = Options.name;
        pub const cleanup = Options.cleanup;
        pub const hash = Options.hash;
        pub const equal = Options.equal;
        pub const is_valid_mode = Options.is_valid_mode;
        pub const valid_fn = Options.valid_fn;
    };
}

/// How one closure reports `Callable.isValid()`.
const ValidityMode = enum {
    /// The engine default: `is_valid_func` stays null and the callable is valid.
    none,
    /// The bound object's instance id must still resolve.
    object_scoped,
    /// The user hook decides; no automatic object check runs.
    custom,
};

fn validateOptions(comptime Ctx: type, comptime options: anytype) void {
    comptime {
        const OptionsT = @TypeOf(options);
        const info = @typeInfo(OptionsT);
        // `.{}` is the empty tuple; any other option shape must be a struct literal.
        const accepted = switch (info) {
            .@"struct" => |struct_info| struct_info.field_names.len == 0 or !struct_info.is_tuple,
            else => false,
        };
        if (!accepted) @compileError(
            "Callable options must be an anonymous struct literal, e.g. .{ .name = \"ping\" }; found: " ++
                @typeName(OptionsT),
        );
        for (info.@"struct".field_names) |key| {
            if (!option_keys.has(key)) @compileError(std.fmt.comptimePrint(
                "Callable has unknown option '.{s}'; supported options are .result, .cleanup, .hash, .equal, .name, and .is_valid.",
                .{key},
            ));
        }
        if (@hasField(OptionsT, "result")) method_result.validateResultOption("Callable", options.result);
        if (@hasField(OptionsT, "hash") != @hasField(OptionsT, "equal")) @compileError(
            "Callable options must set .hash and .equal together; set both or neither.",
        );
        if (@hasField(OptionsT, "cleanup")) {
            checkCallback("cleanup", options.cleanup, &.{*Ctx}, void);
        }
        if (@hasField(OptionsT, "hash")) {
            checkCallback("hash", options.hash, &.{*const Ctx}, u32);
            checkCallback("equal", options.equal, &.{ *const Ctx, *const Ctx }, bool);
        }
        if (@hasField(OptionsT, "is_valid")) validateIsValidValue(Ctx, options.is_valid);
        if (@hasField(OptionsT, "name")) validateName(options.name);
    }
}

/// Rejects `.is_valid = .object_scoped` in an object-less constructor;
/// `allowed_in` names the object-target constructor that accepts it.
fn validateObjectlessValidity(
    comptime Ctx: type,
    comptime options: anytype,
    comptime allowed_in: []const u8,
) void {
    comptime {
        const OptionsT = @TypeOf(options);
        if (@typeInfo(OptionsT) != .@"struct") return;
        if (!@hasField(OptionsT, "is_valid")) return;
        const value = options.is_valid;
        if (@TypeOf(value) == @TypeOf(.enum_literal) and value == .object_scoped) {
            @compileError(std.fmt.comptimePrint(
                "Callable .is_valid = .object_scoped is only allowed in {s}; object liveness needs a bound object.",
                .{allowed_in},
            ));
        }
        validateIsValidValue(Ctx, value);
    }
}

/// Compile-checks one `.is_valid` value: null, `.object_scoped`, or a
/// `fn (*const Ctx) bool` hook that owns the policy.
fn validateIsValidValue(comptime Ctx: type, comptime value: anytype) void {
    const ValueT = @TypeOf(value);
    if (comptime ValueT == @TypeOf(null)) return;
    if (comptime ValueT == @TypeOf(.enum_literal)) {
        if (comptime value == .object_scoped) return;
        @compileError(std.fmt.comptimePrint(
            "Callable .is_valid must be .object_scoped, a 'fn (*const Ctx) bool' hook, or null; " ++
                "found '.{s}'.",
            .{@tagName(value)},
        ));
    }
    if (comptime @typeInfo(ValueT) != .@"fn") @compileError(std.fmt.comptimePrint(
        "Callable .is_valid must be .object_scoped, a 'fn (*const Ctx) bool' hook, or null; found: {s}.",
        .{@typeName(ValueT)},
    ));
    checkCallback("is_valid", value, &.{*const Ctx}, bool);
}

fn checkCallback(
    comptime field_name: []const u8,
    comptime value: anytype,
    comptime Params: []const type,
    comptime Return: type,
) void {
    const Fn = @TypeOf(value);
    const fn_info = switch (@typeInfo(Fn)) {
        .@"fn" => |info| info,
        else => @compileError(callbackMessage(field_name, Params, Return, Fn)),
    };
    if (fn_info.is_generic or fn_info.attrs.varargs or fn_info.param_types.len != Params.len) {
        @compileError(callbackMessage(field_name, Params, Return, Fn));
    }
    inline for (fn_info.param_types, 0..) |maybe_param, index| {
        const Param = maybe_param orelse @compileError(callbackMessage(field_name, Params, Return, Fn));
        if (Param != Params[index]) @compileError(callbackMessage(field_name, Params, Return, Fn));
    }
    if ((fn_info.return_type orelse void) != Return) {
        @compileError(callbackMessage(field_name, Params, Return, Fn));
    }
}

fn callbackMessage(
    comptime field_name: []const u8,
    comptime Params: []const type,
    comptime Return: type,
    comptime Found: type,
) []const u8 {
    return std.fmt.comptimePrint(
        "Callable .{s} must be a non-generic function taking ({s}) and returning '{s}'; found: '{s}'.",
        .{ field_name, paramsText(Params), @typeName(Return), @typeName(Found) },
    );
}

fn paramsText(comptime Params: []const type) []const u8 {
    comptime {
        var text: []const u8 = "";
        for (Params, 0..) |Param, index| {
            if (index != 0) text = text ++ ", ";
            text = text ++ "'" ++ @typeName(Param) ++ "'";
        }
        return text;
    }
}

fn optionCleanup(comptime Ctx: type, comptime options: anytype) ?*const fn (*Ctx) void {
    if (comptime !@hasField(@TypeOf(options), "cleanup")) return null;
    return options.cleanup;
}

fn optionHash(comptime Ctx: type, comptime options: anytype) ?*const fn (*const Ctx) u32 {
    if (comptime !@hasField(@TypeOf(options), "hash")) return null;
    return options.hash;
}

fn optionEqual(comptime Ctx: type, comptime options: anytype) ?*const fn (*const Ctx, *const Ctx) bool {
    if (comptime !@hasField(@TypeOf(options), "equal")) return null;
    return options.equal;
}

/// Reads `.is_valid` into its validity mode.
fn optionValidityMode(comptime options: anytype) ValidityMode {
    if (comptime !@hasField(@TypeOf(options), "is_valid")) return .none;
    const value = options.is_valid;
    if (comptime @TypeOf(value) == @TypeOf(null)) return .none;
    return if (comptime @TypeOf(value) == @TypeOf(.enum_literal)) .object_scoped else .custom;
}

fn optionValidFn(comptime Ctx: type, comptime options: anytype) ?*const fn (*const Ctx) bool {
    if (comptime optionValidityMode(options) != .custom) return null;
    return options.is_valid;
}

fn optionName(comptime options: anytype) [:0]const u8 {
    if (comptime !@hasField(@TypeOf(options), "name")) return default_name;
    return options.name;
}

fn validateName(comptime value: anytype) void {
    if (comptime !isNullTerminatedString(@TypeOf(value))) @compileError(
        "Callable .name must be a null-terminated string literal; found: " ++ @typeName(@TypeOf(value)),
    );
    if (comptime std.mem.indexOfScalar(u8, value, 0) != null) @compileError(
        "Callable .name must not contain interior NUL bytes; engine `append_utf8` truncates at the first NUL.",
    );
    if (comptime !std.unicode.utf8ValidateSlice(value)) @compileError(
        "Callable .name must be valid UTF-8; engine `to_string` strings decode UTF-8.",
    );
}

fn isNullTerminatedString(comptime T: type) bool {
    const info = @typeInfo(T);
    if (info != .pointer) return false;
    const pointer = info.pointer;
    return switch (@typeInfo(pointer.child)) {
        .array => |array| array.child == u8 and array.sentinel_ptr != null,
        else => pointer.child == u8 and pointer.sentinel_ptr != null,
    };
}

/// Function facts of a non-generic, non-variadic callable `subject`.
fn functionShape(comptime subject: []const u8, comptime Fn: type) std.lang.Type.Fn {
    const fn_info = switch (@typeInfo(Fn)) {
        .@"fn" => |info| info,
        else => @compileError(std.fmt.comptimePrint(
            "Callable {s} must be a non-generic function; found: {s}",
            .{ subject, @typeName(Fn) },
        )),
    };
    if (fn_info.is_generic) @compileError(std.fmt.comptimePrint(
        "Callable {s} must be a non-generic function.",
        .{subject},
    ));
    if (fn_info.attrs.varargs) @compileError(std.fmt.comptimePrint(
        "Callable {s} must not be variadic.",
        .{subject},
    ));
    return fn_info;
}

/// Validates the handler signature and returns its function facts. The first
/// parameter is the boxed context pointer; later parameters are call-scoped
/// engine arguments.
fn validateHandler(comptime Ctx: type, comptime handler: anytype) std.lang.Type.Fn {
    const Fn = @TypeOf(handler);
    const fn_info = functionShape("handler", Fn);
    if (fn_info.param_types.len == 0) @compileError(std.fmt.comptimePrint(
        "Callable handler must take '*{s}' or '*const {s}' as its first parameter; found: no parameters.",
        .{ @typeName(Ctx), @typeName(Ctx) },
    ));
    const receiver = fn_info.param_types[0] orelse @compileError(std.fmt.comptimePrint(
        "Callable handler's first parameter must be '*{s}' or '*const {s}'; found: no concrete type.",
        .{ @typeName(Ctx), @typeName(Ctx) },
    ));
    if (comptime reflect.ptrConstness(Ctx, receiver) == null) {
        if (comptime isRawContextPointer(Ctx, receiver)) @compileError(pointerContextMessage(Ctx));
        @compileError(std.fmt.comptimePrint(
            "Callable handler must take '*{s}' or '*const {s}' as its first parameter; found: {s}.",
            .{ @typeName(Ctx), @typeName(Ctx), @typeName(receiver) },
        ));
    }
    inline for (fn_info.param_types[1..], 0..) |maybe_param, index| {
        const Param = maybe_param orelse @compileError(std.fmt.comptimePrint(
            "Callable handler argument {d} has no concrete type.",
            .{index},
        ));
        const context = comptime std.fmt.comptimePrint("Callable handler argument {d}", .{index});
        call.checkEngineArgument(Param, context, .callable);
    }
    return fn_info;
}

/// Validates a member-method signature and returns its function facts. The first
/// parameter is the receiver for `TargetPtr`; later parameters are call-scoped
/// engine arguments.
fn validateMemberMethod(comptime TargetPtr: type, comptime method: anytype) std.lang.Type.Fn {
    const Fn = @TypeOf(method);
    const fn_info = functionShape("member method", Fn);

    const Target = validateMemberTarget(TargetPtr);
    if (fn_info.param_types.len == 0) @compileError(std.fmt.comptimePrint(
        "Callable member method must take its receiver ('*{s}' or '*const {s}') as the first parameter; found: no parameters.",
        .{ @typeName(Target), @typeName(Target) },
    ));
    const receiver = fn_info.param_types[0] orelse @compileError(std.fmt.comptimePrint(
        "Callable member method's first parameter must be its receiver ('*{s}' or '*const {s}'); found: no concrete type.",
        .{ @typeName(Target), @typeName(Target) },
    ));
    validateMemberReceiver(TargetPtr, Target, receiver);
    inline for (fn_info.param_types[1..], 0..) |maybe_param, index| {
        const Param = maybe_param orelse @compileError(std.fmt.comptimePrint(
            "Callable member method argument {d} has no concrete type.",
            .{index},
        ));
        const context = comptime std.fmt.comptimePrint("Callable member method argument {d}", .{index});
        call.checkEngineArgument(Param, context, .callable);
    }
    return fn_info;
}

/// The instance type behind `TargetPtr`; rejects values and multi-item pointers.
fn validateMemberTarget(comptime TargetPtr: type) type {
    const info = @typeInfo(TargetPtr);
    if (info != .pointer or info.pointer.size != .one) @compileError(std.fmt.comptimePrint(
        "Callable member target must be a single-item pointer to an instance ('*T' or '*const T'); found: '{s}'.",
        .{@typeName(TargetPtr)},
    ));
    return info.pointer.child;
}

/// Checks the method receiver against the bound target pointer: it must point at
/// the same instance type and be coercible from `TargetPtr` (a const target
/// requires a const receiver).
fn validateMemberReceiver(comptime TargetPtr: type, comptime Target: type, comptime Receiver: type) void {
    comptime {
        const target_const = @typeInfo(TargetPtr).pointer.attrs.@"const";
        const receiver_info = @typeInfo(Receiver);
        const is_receiver = receiver_info == .pointer and
            receiver_info.pointer.size == .one and
            receiver_info.pointer.child == Target;
        if (!is_receiver) {
            if (target_const) @compileError(std.fmt.comptimePrint(
                "Callable member target is const ('{s}'), so the method receiver must be '*const {s}'; found: {s}.",
                .{ @typeName(TargetPtr), @typeName(Target), @typeName(Receiver) },
            ));
            @compileError(std.fmt.comptimePrint(
                "Callable member method first parameter must be '*{s}' or '*const {s}'; found: {s}.",
                .{ @typeName(Target), @typeName(Target), @typeName(Receiver) },
            ));
        }
        if (target_const and !receiver_info.pointer.attrs.@"const") @compileError(std.fmt.comptimePrint(
            "Callable member target is const ('{s}'), so the method receiver must be '*const {s}'; found: {s}.",
            .{ @typeName(TargetPtr), @typeName(Target), @typeName(Receiver) },
        ));
    }
}

/// True when `Param` is the pointer context value itself instead of `*Ctx` /
/// `*const Ctx`: the context is boxed, so a pointer context needs a pointer to
/// the pointer.
fn isRawContextPointer(comptime Ctx: type, comptime Param: type) bool {
    if (comptime Param != Ctx) return false;
    return reflect.pointerChild(Ctx) != null;
}

fn pointerContextMessage(comptime Ctx: type) []const u8 {
    return std.fmt.comptimePrint(
        "Callable handler first parameter is the raw context pointer '{s}'; the context is boxed, " ++
            "so the handler must take '*{s}' or '*const {s}'. Wrap the pointer in a struct value " ++
            "if the handler should receive the direct pointer.",
        .{ @typeName(Ctx), @typeName(Ctx), @typeName(Ctx) },
    );
}

/// Which leading implementation parameter the payload fills.
const CallableReceiver = enum { closure, member };

/// Engine `call_func`: the first implementation parameter receives the boxed
/// context (`closure`) or the stored target (`member`).
fn makeCallFunc(
    comptime PayloadT: type,
    comptime Entry: type,
    comptime receiver: CallableReceiver,
) interface.CallableCustomCall {
    return &struct {
        fn callFunc(
            callable_userdata: ?*anyopaque,
            p_args: [*c]const interface.ConstVariantPtr,
            p_argument_count: interface.Int,
            r_return: interface.VariantPtr,
            r_error: ?*interface.CallError,
        ) callconv(.c) void {
            if (!call.variant.prepareCall(Entry, 1, p_argument_count, r_return, r_error)) return;

            const payload = payloadOf(PayloadT, callable_userdata) orelse {
                call.variant.setCallError(r_error, .instance_is_null, -1, 0);
                return;
            };
            var args: std.meta.ArgsTuple(Entry.Fn) = undefined;
            if (comptime receiver == .closure) {
                args[0] = &payload.context;
            } else {
                args[0] = payload.context.instance;
            }
            call.variant.invoke(Entry, 1, p_args, &args, r_return, r_error);
        }
    }.callFunc;
}

fn makeIsValidFunc(comptime PayloadT: type, comptime Entry: type) interface.CallableCustomIsValid {
    return switch (comptime Entry.is_valid_mode) {
        .none => null,
        .object_scoped => makeObjectScopedValidFunc(PayloadT),
        .custom => makeCustomValidFunc(PayloadT, Entry),
    };
}

/// Object-liveness validity: the bound instance id must still resolve.
fn makeObjectScopedValidFunc(comptime PayloadT: type) interface.CallableCustomIsValid {
    return &struct {
        fn isValid(callable_userdata: ?*anyopaque) callconv(.c) bool {
            const payload = payloadOf(PayloadT, callable_userdata) orelse return false;
            return dispatcher.dispatch(.object_get_instance_from_id, .{payload.object_id}) != null;
        }
    }.isValid;
}

/// User-hook validity; the hook owns the policy and no automatic object check runs.
fn makeCustomValidFunc(comptime PayloadT: type, comptime Entry: type) interface.CallableCustomIsValid {
    return &struct {
        fn isValid(callable_userdata: ?*anyopaque) callconv(.c) bool {
            const payload = payloadOf(PayloadT, callable_userdata) orelse return false;
            const valid_fn = comptime Entry.valid_fn.?;
            return valid_fn(&payload.context);
        }
    }.isValid;
}

/// Frees the heap payload once with its allocator, after cleanup.
fn makeFreeFunc(comptime PayloadT: type) interface.CallableCustomFree {
    return &struct {
        fn free(callable_userdata: ?*anyopaque) callconv(.c) void {
            const payload = payloadOf(PayloadT, callable_userdata) orelse return;
            if (payload.cleanup) |cleanup| cleanup(&payload.context);
            const allocation: *Box(PayloadT) = @alignCast(@fieldParentPtr("payload", payload));
            allocation.allocator.destroy(allocation);
        }
    }.free;
}

fn makeHashFunc(comptime PayloadT: type) interface.CallableCustomHash {
    return &struct {
        fn hash(callable_userdata: ?*anyopaque) callconv(.c) u32 {
            const payload = payloadOf(PayloadT, callable_userdata) orelse return 0;
            return payload.hash;
        }
    }.hash;
}

fn makeEqualFunc(comptime PayloadT: type) interface.CallableCustomEqual {
    return &struct {
        fn equal(a_userdata: ?*anyopaque, b_userdata: ?*anyopaque) callconv(.c) bool {
            const a = payloadOf(PayloadT, a_userdata) orelse return false;
            const b = payloadOf(PayloadT, b_userdata) orelse return false;
            if (a.entry_token != b.entry_token) return false;
            const equal_fn = a.equal orelse return false;
            if (b.equal != equal_fn) return false;
            return equal_fn(&a.context, &b.context);
        }
    }.equal;
}

/// Orders across entries by entry token, then within an entry by cached hash.
fn makeLessFunc(comptime PayloadT: type) interface.CallableCustomLessThan {
    return &struct {
        fn lessThan(a_userdata: ?*anyopaque, b_userdata: ?*anyopaque) callconv(.c) bool {
            const a = payloadOf(PayloadT, a_userdata) orelse return false;
            const b = payloadOf(PayloadT, b_userdata) orelse return false;
            if (a.entry_token != b.entry_token) return @intFromPtr(a.entry_token) < @intFromPtr(b.entry_token);
            return a.hash < b.hash;
        }
    }.lessThan;
}

fn makeToStringFunc(comptime PayloadT: type) interface.CallableCustomToString {
    return &struct {
        fn toString(
            callable_userdata: ?*anyopaque,
            r_is_valid: [*c]bool,
            r_out: interface.StringPtr,
        ) callconv(.c) void {
            const payload = payloadOf(PayloadT, callable_userdata) orelse {
                if (r_is_valid != null) r_is_valid[0] = false;
                return;
            };
            const raw_out = r_out orelse {
                if (r_is_valid != null) r_is_valid[0] = false;
                return;
            };
            const text = builtins.String.fromUtf8(payload.name) catch {
                if (r_is_valid != null) r_is_valid[0] = false;
                return;
            };
            // The engine passes a default-constructed empty String; replace it.
            const out: *builtins.String = @ptrCast(@alignCast(raw_out));
            out.deinit();
            out.* = text;
            if (r_is_valid != null) r_is_valid[0] = true;
        }
    }.toString;
}

fn makeArgumentCountFunc(comptime Entry: type) interface.CallableCustomGetArgumentCount {
    return &struct {
        fn getArgumentCount(_: ?*anyopaque, r_is_valid: [*c]bool) callconv(.c) interface.Int {
            if (r_is_valid != null) r_is_valid[0] = true;
            return @intCast(Entry.argument_count);
        }
    }.getArgumentCount;
}

const option_keys = std.StaticStringMap(void).initComptime(.{
    .{ "result", {} },
    .{ "cleanup", {} },
    .{ "hash", {} },
    .{ "equal", {} },
    .{ "name", {} },
    .{ "is_valid", {} },
});

const std = @import("std");

const bindings = @import("bindings");
const interface = bindings.interface;

const method_result = @import("annotations/method_result.zig");
const builtins = @import("builtins/builtins.zig");
const call = @import("call.zig");
const classes = @import("classes/classes.zig");
const reflect = @import("reflect/reflect.zig");
const dispatcher = @import("dispatcher.zig");
