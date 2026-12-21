//! Typed construction of registered engine and extension classes.

/// Constructs `T` and sends `NOTIFICATION_POSTINITIALIZE`.
pub inline fn construct(comptime T: type) ConstructType(T) {
    return Construct(T)();
}

/// Returns a zero-argument constructor for `T`, suitable for a class-level
/// `pub const construct` declaration. The constructor completes
/// `NOTIFICATION_POSTINITIALIZE`; use `constructRaw` only when a caller owns
/// the post-initialize step.
pub fn Construct(comptime T: type) @Fn(&.{}, &.{}, ConstructType(T), .{ .@"callconv" = .@"inline" }) {
    return struct {
        inline fn f() ConstructType(T) {
            return constructRaw(T, true);
        }
    }.f;
}

/// Constructs `T` without sending `NOTIFICATION_POSTINITIALIZE`. The caller
/// must send it exactly once after the extension instance is initialized.
pub inline fn constructRaw(comptime T: type, comptime post_initialize: bool) ConstructType(T) {
    const class_name: builtins.StringName = .fromComptimeLatin1(reflect.className(T));
    const raw = dispatcher.dispatch(.classdb_construct_object3, .{&class_name}) orelse return .empty;
    if (comptime reflect.isEngineObjectClass(T)) {
        const base: *T = @ptrCast(raw);
        if (comptime post_initialize) {
            base.notification(classes.core.Object.notification_postinitialize, .{});
        }
        return .{ .ptr = base };
    } else {
        const Base = reflect.EngineBaseType(T);
        const base: *Base = @ptrCast(raw);
        const instance = base.asInstance(T) orelse {
            if (comptime reflect.isRefCounted(Base)) {
                ownership.releaseRefCounted(*Base, base);
            } else {
                classes.core.Object.destroy(@ptrCast(base));
            }
            return .empty;
        };

        if (comptime post_initialize) {
            base.notification(classes.core.Object.notification_postinitialize, .{});
        }

        return .{ .ptr = instance };
    }
}

fn ConstructType(comptime T: type) type {
    if (!reflect.isClassType(T)) @compileError("Expected a engine class or extension class.");
    return if (reflect.isRefCounted(T))
        ownership.Ref(T)
    else
        ownership.Owned(T);
}

const builtins = @import("builtins/builtins.zig");
const classes = @import("classes/classes.zig");
const ownership = @import("ownership.zig");
const reflect = @import("reflect/reflect.zig");
const dispatcher = @import("dispatcher.zig");
