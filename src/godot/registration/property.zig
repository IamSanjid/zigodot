//! Static ClassDB property backend: registers one generated accessor method per
//! `Property` field, then the `PropertyGroups` sections and static property
//! entries in `property.layout` order, and builds the class-level revert
//! callbacks installed by `Registry` for classes with a `.revert` field. See
//! docs/properties.md.
//!
//! Class-level member-name conflicts are checked by
//! `registration/member_names.zig` before the post-registration families run;
//! these helpers assume the preflight passed.

/// True when `T` declares at least one `Property` field.
pub fn hasPropertyFields(comptime T: type) bool {
    return comptime property.findPropertyFieldNames(T).len != 0;
}

/// True when `T` declares at least one property with `.revert`.
pub fn hasRevertFields(comptime T: type) bool {
    return comptime property.findRevertFields(T).len != 0;
}

/// The class-level property revert callback pair composed into
/// `ClassCreationInfo6`.
pub const RevertCallbacks = struct {
    can_revert: interface.ClassPropertyCanRevert,
    get_revert: interface.ClassPropertyGetRevert,
};

/// Selects the revert callback pair for `T`: both null unless a field declares
/// `.revert`. Callback selection stays property-backend policy, so `Registry`
/// only composes the pair into the creation info, like `CreateInstance` and
/// `FreeInstance`.
pub fn revertCallbacks(comptime T: type) RevertCallbacks {
    if (comptime !hasRevertFields(T)) {
        return .{ .can_revert = null, .get_revert = null };
    }
    return .{
        .can_revert = PropertyCanRevert(T),
        .get_revert = PropertyGetRevert(T),
    };
}

/// Builds the engine `property_can_revert_func` for `T`; `revertCallbacks` picks
/// it only when the class declares a revert field.
pub fn PropertyCanRevert(comptime T: type) interface.ClassPropertyCanRevert {
    return &struct {
        fn f(_: interface.ClassInstancePtr, p_name: interface.ConstStringNamePtr) callconv(.c) bool {
            const name = stringName(p_name) orelse return false;
            inline for (comptime property.findRevertFields(T)) |revert_field| {
                const engine_name = builtins.StringName.fromComptimeLatin1(revert_field.godot_name);
                if (name.opEqlStringName(&engine_name)) return true;
            }
            return false;
        }
    }.f;
}

/// Builds the engine `property_get_revert_func` for `T`; the revert value is
/// borrowed and copied into the engine-owned Variant slot.
pub fn PropertyGetRevert(comptime T: type) interface.ClassPropertyGetRevert {
    return &struct {
        fn f(
            p_instance: interface.ClassInstancePtr,
            p_name: interface.ConstStringNamePtr,
            r_ret: interface.VariantPtr,
        ) callconv(.c) bool {
            const instance: *const T = @ptrCast(@alignCast(p_instance orelse return false));
            const name = stringName(p_name) orelse return false;
            const out = variantSlot(r_ret) orelse return false;
            inline for (comptime property.findRevertFields(T)) |revert_field| {
                const engine_name = builtins.StringName.fromComptimeLatin1(revert_field.godot_name);
                if (name.opEqlStringName(&engine_name)) {
                    const Value = property.PropertyValueType(@FieldType(T, revert_field.field_name));
                    const value: Value = property.revertValue(T, revert_field.field_name, instance);
                    conversion.encodeVariant(Value, value, out);
                    return true;
                }
            }
            return false;
        }
    }.f;
}

/// The engine property name passed to a class-level callback.
fn stringName(raw: interface.ConstStringNamePtr) ?*const builtins.StringName {
    const pointer = raw orelse return null;
    return @ptrCast(@alignCast(pointer));
}

/// The engine-initialized Variant result slot: assign it, never placement-write
/// or destroy it.
fn variantSlot(raw: interface.VariantPtr) ?*builtins.Variant {
    const pointer = raw orelse return null;
    return @ptrCast(@alignCast(pointer));
}

/// Registers the generated getter/setter methods for every `Property` field on
/// `T`. Must run before `registerProperties`: the engine resolves the setter and
/// getter names at property registration time and drops a property whose
/// accessor method is missing.
pub fn registerAccessors(
    comptime T: type,
    library: interface.ClassLibraryPtr,
    class_name: *const builtins.StringName,
) void {
    if (comptime !hasPropertyFields(T)) return;

    inline for (comptime property.findPropertyFieldNames(T)) |field_name| {
        methods.registerEntry(AccessorEntry(T, field_name, .get), library, class_name);
        if (comptime property.setterFn(T, field_name) != null) {
            methods.registerEntry(AccessorEntry(T, field_name, .set), library, class_name);
        }
    }
}

/// Registers `T`'s property groups and static properties in `property.layout`
/// order; hidden properties follow in declaration order. The accessor methods
/// from `registerAccessors` must be registered first.
pub fn registerProperties(
    comptime T: type,
    library: interface.ClassLibraryPtr,
    class_name: *const builtins.StringName,
) void {
    if (comptime !hasPropertyFields(T)) return;

    const descs = comptime property.descriptors(T);
    inline for (comptime property.layout(T)) |layout_entry| {
        switch (layout_entry) {
            .section => |section| registerSection(section, library, class_name),
            .field => |desc_index| registerProperty(T, descs[desc_index], library, class_name),
        }
    }
    // Hidden properties are engine members too: usage 0 only keeps them out of
    // the visible property list, so set/get dispatch still reaches them.
    inline for (comptime descs) |desc| {
        if (comptime property.usageBits(desc.usage) == 0) {
            registerProperty(T, desc, library, class_name);
        }
    }
}

/// Engine group hint string from the section prefix and effective depth:
/// `""`, `"<prefix>"`, `",<depth>"`, or `"<prefix>,<depth>"`. The engine reads
/// slice 0 as the field-name prefix and slice 1 as the inspector indent depth.
pub fn sectionPrefix(comptime section: property.Section) [:0]const u8 {
    if (section.prefix.len == 0 and section.depth == 0) return "";
    if (section.prefix.len == 0) return std.fmt.comptimePrint(",{d}", .{section.depth});
    if (section.depth == 0) return std.fmt.comptimePrint("{s}", .{section.prefix});
    return std.fmt.comptimePrint("{s},{d}", .{ section.prefix, section.depth });
}

/// One engine method entry for a generated property accessor. The declarations
/// match the resolved `annotations.findMethods` entries so
/// `methods.registerEntry` builds the same metadata and call adapters.
fn AccessorEntry(
    comptime Owner: type,
    comptime field_name: [:0]const u8,
    comptime accessor: property.Accessor,
) type {
    return switch (comptime accessor) {
        .get => GetterEntry(Owner, field_name),
        .set => SetterEntry(Owner, field_name),
    };
}

fn GetterEntry(comptime Owner: type, comptime field_name: [:0]const u8) type {
    const F = @FieldType(Owner, field_name);
    const Value = F.PropertyFor;
    const engine_name = comptime property.accessorName(.get, field_name);
    if (comptime F.index >= 0) {
        return struct {
            pub const name = engine_name;
            pub const implementation = struct {
                fn get(owner: *Owner, index: i64) Value {
                    _ = index;
                    return property.getFieldValue(Owner, field_name, owner);
                }
            }.get;
            pub const Fn = @TypeOf(implementation);
            pub const Return = Value;
            pub const result_mode: method_result.ResultMode = .borrow;
            pub const is_static = false;
            pub const is_const = false;

            pub fn argName(comptime index: usize) [:0]const u8 {
                return switch (comptime index) {
                    0 => "index",
                    else => @compileError("indexed getter accessor takes exactly one engine argument"),
                };
            }
        };
    }
    return struct {
        pub const name = engine_name;
        pub const implementation = property.getterFn(Owner, field_name);
        pub const Fn = @TypeOf(implementation);
        pub const Return = Value;
        pub const result_mode: method_result.ResultMode = .borrow;
        pub const is_static = false;
        pub const is_const = false;

        pub fn argName(_: usize) [:0]const u8 {
            @compileError("non-indexed getter accessor takes no engine arguments");
        }
    };
}

fn SetterEntry(comptime Owner: type, comptime field_name: [:0]const u8) type {
    const F = @FieldType(Owner, field_name);
    const Value = F.PropertyFor;
    const engine_name = comptime property.accessorName(.set, field_name);
    if (comptime F.index >= 0) {
        return struct {
            pub const name = engine_name;
            pub const implementation = struct {
                fn set(owner: *Owner, index: i64, value: Value) void {
                    _ = index;
                    property.setFieldValue(Owner, field_name, owner, value);
                }
            }.set;
            pub const Fn = @TypeOf(implementation);
            pub const Return = void;
            pub const result_mode: method_result.ResultMode = .none;
            pub const is_static = false;
            pub const is_const = false;
            /// The value becomes field storage; the adapter must decode it as owned.
            pub const argument_ownership = call.ArgumentOwnership.owned;

            pub fn argName(comptime index: usize) [:0]const u8 {
                return switch (comptime index) {
                    0 => "index",
                    1 => "value",
                    else => @compileError("indexed setter accessor takes exactly two engine arguments"),
                };
            }
        };
    }
    return struct {
        pub const name = engine_name;
        pub const implementation = property.setterFn(Owner, field_name).?;
        pub const Fn = @TypeOf(implementation);
        pub const Return = void;
        pub const result_mode: method_result.ResultMode = .none;
        pub const is_static = false;
        pub const is_const = false;
        /// The value becomes field storage; the adapter must decode it as owned.
        pub const argument_ownership = call.ArgumentOwnership.owned;

        pub fn argName(comptime index: usize) [:0]const u8 {
            return switch (comptime index) {
                0 => "value",
                else => @compileError("setter accessor takes exactly one engine argument"),
            };
        }
    };
}

fn registerSection(
    comptime section: property.Section,
    library: interface.ClassLibraryPtr,
    class_name: *const builtins.StringName,
) void {
    // The engine copies the String payloads during the call.
    const section_name = builtins.String.fromComptimeLatin1(section.name);
    const prefix = builtins.String.fromComptimeLatin1(sectionPrefix(section));
    // The registration family follows the section tree: a nested section is a
    // subgroup even when `.depth` overrides its inspector indent.
    if (comptime !section.is_subgroup) {
        runtime.dispatch(.classdb_register_extension_class_property_group, .{
            library,
            class_name,
            &section_name,
            &prefix,
        });
    } else {
        runtime.dispatch(.classdb_register_extension_class_property_subgroup, .{
            library,
            class_name,
            &section_name,
            &prefix,
        });
    }
}

fn registerProperty(
    comptime T: type,
    comptime desc: property.PropertyDescriptor,
    library: interface.ClassLibraryPtr,
    class_name: *const builtins.StringName,
) void {
    // Cached static StringNames: the engine copies the payloads; do not deinit.
    var name = builtins.StringName.fromComptimeLatin1(desc.godot_name);
    var property_class_name = builtins.StringName.fromComptimeLatin1(propertyClassName(desc));
    var hint_string = builtins.String.fromComptimeLatin1(desc.hint_string);
    const info: interface.PropertyInfo = .{
        .type = requiredVariantType(T, desc),
        .name = @as(interface.StringNamePtr, @ptrCast(&name)),
        .class_name = @as(interface.StringNamePtr, @ptrCast(&property_class_name)),
        .hint = @backingInt(desc.hint),
        .hint_string = @as(interface.StringPtr, @ptrCast(&hint_string)),
        .usage = property.usageBits(desc.usage),
    };

    var getter_name = builtins.StringName.fromComptimeLatin1(property.accessorName(.get, desc.field_name));
    var setter_name = if (comptime property.setterFn(T, desc.field_name) != null)
        builtins.StringName.fromComptimeLatin1(property.accessorName(.set, desc.field_name))
    else
        builtins.StringName.fromComptimeLatin1("");

    if (desc.index >= 0) {
        runtime.dispatch(.classdb_register_extension_class_property_indexed, .{
            library,
            class_name,
            @as(?*const interface.PropertyInfo, &info),
            &setter_name,
            &getter_name,
            desc.index,
        });
    } else {
        runtime.dispatch(.classdb_register_extension_class_property, .{
            library,
            class_name,
            @as(?*const interface.PropertyInfo, &info),
            &setter_name,
            &getter_name,
        });
    }
}

/// Variant type for a property value, or a compile error when unsupported.
fn requiredVariantType(
    comptime T: type,
    comptime desc: property.PropertyDescriptor,
) interface.VariantType {
    if (desc.type) |variant_type| return variant_type;
    return comptime conversion.variantType(desc.value_type) orelse {
        if (desc.value_type == builtins.Variant) @compileError(std.fmt.comptimePrint(
            "Property '{s}.{s}' stores Variant transparently; add an explicit '.type = ...'.",
            .{ @typeName(T), desc.field_name },
        ));
        @compileError(std.fmt.comptimePrint(
            "Property '{s}.{s}' has no Variant type for declared type '{s}'. " ++
                "Declare a custom Conversion marker for the type.",
            .{ @typeName(T), desc.field_name, @typeName(desc.value_type) },
        ));
    };
}

/// Engine class name for a property: an explicit descriptor override wins,
/// otherwise the class behind the converter's engine type.
fn propertyClassName(comptime desc: property.PropertyDescriptor) [:0]const u8 {
    if (desc.class_name) |class_name| return class_name;
    return comptime conversion.engineClassName(desc.value_type);
}

const std = @import("std");

const bindings = @import("bindings");
const interface = bindings.interface;

const method_result = @import("../annotations/method_result.zig");
const property = @import("../annotations/property.zig");
const builtins = @import("../builtins/builtins.zig");
const call = @import("../call.zig");
const conversion = @import("../conversion.zig");
const runtime = @import("../runtime.zig");
const methods = @import("methods.zig");
