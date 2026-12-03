//! Method registration metadata and adapter wiring. Arguments decode per one
//! entry's declared argument ownership and results encode per
//! `Entry.result_mode`; the engine call paths live in `call.zig`. See
//! docs/classdb.md#result-ownership.

/// The two engine adapters built for one resolved method entry.
pub const Callbacks = struct {
    call_func: interface.ClassMethodCall,
    ptrcall_func: interface.ClassMethodPtrCall,
};

/// Registers every method declared by `T`. `StringName` construction and
/// dispatch need an initialized engine; all registration storage is call-scoped.
pub fn registerMethods(
    comptime T: type,
    library: interface.ClassLibraryPtr,
    class_name: *const builtins.StringName,
) void {
    const entries = comptime annotations.findMethods(T);
    inline for (entries) |Entry| registerEntry(Entry, library, class_name);
}

/// Builds both engine adapters for one `findMethods` entry type.
///
/// The adapters are non-capturing: the class instance arrives as
/// `p_instance`, so `method_userdata` stays null.
pub fn callbacks(comptime Entry: type) Callbacks {
    return .{
        .call_func = call.variant.makeCallback(Entry),
        .ptrcall_func = call.ptrcall.makeCallback(Entry),
    };
}

/// Engine `GDExtensionClassMethodFlags` bits for one resolved entry: the
/// default normal-method flags plus `const` and `static`.
pub fn methodFlags(comptime Entry: type) u32 {
    var flags: interface.ClassMethodFlags = .default;
    flags.@"const" = Entry.is_const;
    flags.static = Entry.is_static;
    return @bitCast(flags);
}

/// Registers one resolved method entry. The annotation layer builds these for
/// `Method` markers; generated property accessors build entries with the same
/// declarations and reuse this metadata/adapter path.
pub fn registerEntry(
    comptime Entry: type,
    library: interface.ClassLibraryPtr,
    class_name: *const builtins.StringName,
) void {
    const function = @typeInfo(Entry.Fn).@"fn";
    const offset = comptime call.argumentOffset(Entry);
    const argument_count = comptime call.argumentCount(Entry, offset);
    const Return = Entry.Return;

    const method_name = builtins.StringName.fromComptimeLatin1(Entry.name);
    const hint_string = builtins.String.fromComptimeLatin1("");

    var argument_names: [argument_count]builtins.StringName = undefined;
    var argument_class_names: [argument_count]builtins.StringName = undefined;
    var argument_infos: [argument_count]interface.PropertyInfo = undefined;
    var argument_metadata: [argument_count]interface.ClassMethodArgumentMetadata = undefined;
    inline for (0..argument_count) |index| {
        const Param = function.param_types[offset + index].?;
        argument_names[index] = builtins.StringName.fromComptimeLatin1(Entry.argName(index));
        argument_class_names[index] =
            builtins.StringName.fromComptimeLatin1(comptime conversion.engineClassName(Param));
        argument_metadata[index] = .none;
        argument_infos[index] = .{
            .type = conversion.variantTypeOrNil(Param),
            .name = @as(interface.StringNamePtr, @ptrCast(&argument_names[index])),
            .class_name = @as(interface.StringNamePtr, @ptrCast(&argument_class_names[index])),
            .hint = 0,
            .hint_string = @as(interface.StringPtr, @ptrCast(@constCast(&hint_string))),
            .usage = comptime valueUsage(Param),
        };
    }

    // The engine reads the return fields only when `has_return_value` is set; a
    // return-less method still gets valid storage so the field can stay null.
    const return_name = builtins.StringName.fromComptimeLatin1("");
    const return_class_name =
        builtins.StringName.fromComptimeLatin1(comptime conversion.engineClassName(Return));
    const return_info: interface.PropertyInfo = .{
        .type = conversion.variantTypeOrNil(Return),
        .name = @as(interface.StringNamePtr, @ptrCast(@constCast(&return_name))),
        .class_name = @as(interface.StringNamePtr, @ptrCast(@constCast(&return_class_name))),
        .hint = 0,
        .hint_string = @as(interface.StringPtr, @ptrCast(@constCast(&hint_string))),
        .usage = comptime valueUsage(Return),
    };
    const return_info_ptr: ?*interface.PropertyInfo = if (comptime Return == void)
        null
    else
        @ptrCast(@constCast(&return_info));

    const adapters = callbacks(Entry);
    const method_info: interface.ClassMethodInfo = .{
        .name = @as(interface.StringNamePtr, @ptrCast(@constCast(&method_name))),
        .method_userdata = null,
        .call_func = adapters.call_func,
        .ptrcall_func = adapters.ptrcall_func,
        .method_flags = methodFlags(Entry),
        .has_return_value = comptime Return != void,
        .return_value_info = return_info_ptr,
        .return_value_metadata = .none,
        .argument_count = @intCast(argument_count),
        .arguments_info = if (argument_count == 0)
            null
        else
            @as(?*interface.PropertyInfo, @ptrCast(&argument_infos)),
        .arguments_metadata = if (argument_count == 0)
            null
        else
            @as([*c]interface.ClassMethodArgumentMetadata, @ptrCast(&argument_metadata)),
        .default_argument_count = 0,
        .default_arguments = null,
    };

    runtime.dispatch(.classdb_register_extension_class_method, .{
        library,
        class_name,
        &method_info,
    });
}

/// Extra `PropertyInfo.usage` flag for one engine value: GDScript needs
/// `PROPERTY_USAGE_NIL_IS_VARIANT` to treat an untyped Variant slot as Variant,
/// not void.
fn valueUsage(comptime Value: type) u32 {
    if (comptime Value == builtins.Variant) {
        const usage: enums.PropertyUsageFlags = .{ .nil_is_variant = true };
        return @bitCast(usage);
    }
    return 0;
}

const bindings = @import("bindings");
const enums = bindings.enums;
const interface = bindings.interface;

const annotations = @import("../annotations/annotations.zig");
const builtins = @import("../builtins/builtins.zig");
const call = @import("../call.zig");
const conversion = @import("../conversion.zig");
const runtime = @import("../runtime.zig");
