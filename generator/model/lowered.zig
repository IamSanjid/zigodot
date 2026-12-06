pub const Lowered = struct {
    builtins: []const Builtin,
    classes: []const Class,
    globals: Globals,
    native_structures: []const NativeStructure,
    singletons: []const Singleton,
    utility_functions: []const UtilityFunction,
};

pub const Builtin = struct {
    name: []const u8,

    site: Provenance = .{},

    declared: bool,

    docs: ClassDocs,

    has_destructor: bool = false,

    size: usize,

    alignment: usize,

    is_opaque: bool,

    members: []const BuiltinMember,

    methods: []const BuiltinMethod,

    constructors: []const BuiltinConstructor,

    operators: []const BuiltinOperator,

    enums: []const ClassEnum = &.{},
};

pub const BuiltinMethod = struct {
    name: []const u8,

    description: ?[]const u8 = null,

    is_vararg: bool = false,

    is_const: bool = false,

    is_static: bool = false,

    hash: u32 = 0,

    hash_compatibility: []const u32 = &.{},
    arguments: []const BuiltinArgument,
    returns: BuiltinTypeUse,
};

pub const BuiltinConstructor = struct {
    index: usize,

    description: ?[]const u8 = null,
    arguments: []const BuiltinArgument,
};

pub const BuiltinOperator = struct {
    name: []const u8,

    description: ?[]const u8 = null,

    right_type: ?[]const u8 = null,
    returns: BuiltinTypeUse,
    right: ?BuiltinTypeUse = null,
};

pub const BuiltinArgument = struct {
    name: []const u8,

    type: []const u8,

    meta: ?[]const u8 = null,

    default_value: ?[]const u8 = null,
    type_use: BuiltinTypeUse,
};

pub const BuiltinTypeUse = struct {
    raw: []const u8,

    position: TypePosition,

    semantic_id: SemanticTypeId,
};

pub const BuiltinMember = struct {
    name: []const u8,

    offset: usize,

    meta: []const u8,

    type: builtin_member.Type,

    semantic_id: ?SemanticTypeId = null,

    doc: ?[]const u8 = null,
};

pub const Globals = struct {
    constants: []const GlobalConstant,
    enums: []const GlobalEnum,
};

pub const GlobalConstant = struct {
    name: []const u8,

    value: i128,

    description: ?[]const u8 = null,
};

pub const GlobalEnum = struct {
    name: []const u8,

    is_bitfield: bool = false,

    values: []const GlobalEnumValue = &.{},
};

pub const GlobalEnumValue = struct {
    name: []const u8,

    value: i64,

    description: ?[]const u8 = null,
};

pub const NativeStructure = struct {
    name: []const u8,

    members: []const NativeMember = &.{},
};

pub const NativeMember = struct {
    name: []const u8,

    type: NativeMemberType,

    semantic_id: ?SemanticTypeId = null,

    array_len: ?usize = null,
};

pub const NativeMemberType = union(enum) {
    class: *const model.Class,

    builtin: []const u8,

    native_structure: []const u8,

    class_enum: ClassEnumRef,

    primitive: []const u8,

    real_t,

    object_id,
};

pub const ClassEnumRef = struct {
    class: *const model.Class,
    name: []const u8,
};

pub const Singleton = struct {
    name: []const u8,

    class: *const model.Class,
};

pub const TypeUse = struct {
    raw: []const u8,

    position: TypePosition,

    semantic_id: SemanticTypeId,

    scalar: ?abi.Scalar = null,
};

pub const ProjectedTypeUse = struct {
    type_id: TypeId,

    semantic_id: SemanticTypeId,

    scalar: ?abi.Scalar = null,

    is_enum: bool = false,

    is_bitfield: bool = false,

    bitfield_bits: u8 = 32,
};

pub const UtilityFunction = struct {
    name: []const u8,

    description: ?[]const u8 = null,

    category: []const u8,

    is_vararg: bool = false,

    hash: u32 = 0,

    hash_compatibility: []const u32 = &.{},
    arguments: []const UtilityArgument,
    returns: TypeUse,
};

pub const UtilityArgument = struct {
    name: []const u8,
    type_use: TypeUse,
};

pub fn lower(
    arena: Allocator,
    schema: Schema,
    config: BuildConfiguration,
    catalog: []const builtin_catalog.Entry,
    resolver: *const TypeResolver,
    semantic: *SemanticTypes,
) !Lowered {
    return .{
        .builtins = try buildBuiltins(arena, schema, config, catalog, resolver, semantic),
        .classes = try buildClasses(arena, schema, resolver, semantic),
        .globals = try buildGlobals(arena, schema.global_constants, schema.global_enums),
        .native_structures = try buildNativeStructures(arena, schema, resolver, semantic),
        .singletons = try buildSingletons(arena, resolver, schema.singletons),
        .utility_functions = try buildUtilityFunctions(arena, semantic, resolver, schema.utility_functions),
    };
}

fn buildBuiltins(
    arena: Allocator,
    schema: Schema,
    config: BuildConfiguration,
    catalog: []const builtin_catalog.Entry,
    resolver: *const TypeResolver,
    semantic: *SemanticTypes,
) ![]const Builtin {
    const offsets = schema.offsetsFor(@tagName(config));
    const builtins = try arena.alloc(Builtin, catalog.len);
    for (catalog, 0..) |entry, index| {
        const class = if (entry.class != null)
            (resolver.builtinClass(entry.name) orelse {
                plan_verify.report("Missing builtin class metadata for {s}", .{entry.name});
                return error.MissingBuiltinClass;
            }).*
        else
            model.BuiltinClass{ .name = entry.name };

        const member_offsets = if (entry.class != null)
            builtin_catalog.findOffsets(offsets, entry.name)
        else
            null;
        builtins[index] = .{
            .name = class.name,
            .site = Provenance.of(.builtin, class.name),
            .declared = entry.class != null,
            .docs = .{ .brief = class.brief_description, .description = class.description },
            .has_destructor = class.has_destructor,
            .size = entry.size,
            .alignment = model_types.builtinAlignment(config, class.name),
            .is_opaque = member_offsets == null,
            .members = try buildBuiltinMembers(arena, resolver, semantic, class, member_offsets orelse &.{}),
            .methods = try buildBuiltinMethods(arena, resolver, semantic, class.name, class.methods),
            .constructors = try buildBuiltinConstructors(arena, resolver, semantic, class.name, class.constructors),
            .operators = try buildBuiltinOperators(arena, resolver, semantic, class.name, class.operators),
            .enums = try buildBuiltinEnums(arena, class.enums),
        };
    }
    return builtins;
}

fn buildBuiltinEnums(arena: Allocator, decls: []const model.GlobalEnum) ![]const ClassEnum {
    const enums = try arena.alloc(ClassEnum, decls.len);
    for (decls, 0..) |decl, index| enums[index] = try buildClassEnum(arena, decl);
    return enums;
}

fn buildBuiltinMethods(
    arena: Allocator,
    resolver: *const TypeResolver,
    semantic: *SemanticTypes,
    owner: []const u8,
    decls: []const model.Method,
) ![]const BuiltinMethod {
    const methods = try arena.alloc(BuiltinMethod, decls.len);
    for (decls, 0..) |decl, index| {
        methods[index] = .{
            .name = decl.name,
            .description = decl.description,
            .is_vararg = decl.is_vararg,
            .is_const = decl.is_const,
            .is_static = decl.is_static,
            .hash = decl.hash,
            .hash_compatibility = decl.hash_compatibility,
            .arguments = try buildBuiltinArguments(arena, resolver, semantic, owner, decl.arguments),
            .returns = try lowerBuiltinTypeUse(resolver, semantic, owner, decl.return_type, .return_value),
        };
    }
    return methods;
}

fn buildBuiltinConstructors(
    arena: Allocator,
    resolver: *const TypeResolver,
    semantic: *SemanticTypes,
    owner: []const u8,
    decls: []const model.Constructor,
) ![]const BuiltinConstructor {
    const constructors = try arena.alloc(BuiltinConstructor, decls.len);
    for (decls, 0..) |decl, index| {
        constructors[index] = .{
            .index = decl.index,
            .description = decl.description,
            .arguments = try buildBuiltinArguments(arena, resolver, semantic, owner, decl.arguments),
        };
    }
    return constructors;
}

fn buildBuiltinOperators(
    arena: Allocator,
    resolver: *const TypeResolver,
    semantic: *SemanticTypes,
    owner: []const u8,
    decls: []const model.Operator,
) ![]const BuiltinOperator {
    const operators = try arena.alloc(BuiltinOperator, decls.len);
    for (decls, 0..) |decl, index| {
        operators[index] = .{
            .name = decl.name,
            .description = decl.description,
            .right_type = decl.right_type,
            .returns = try lowerBuiltinTypeUse(resolver, semantic, owner, decl.return_type, .return_value),
            .right = if (decl.right_type) |raw|
                try lowerBuiltinTypeUse(resolver, semantic, owner, raw, .argument)
            else
                null,
        };
    }
    return operators;
}

fn buildBuiltinArguments(
    arena: Allocator,
    resolver: *const TypeResolver,
    semantic: *SemanticTypes,
    owner: []const u8,
    decls: []const model.Argument,
) ![]const BuiltinArgument {
    const arguments = try arena.alloc(BuiltinArgument, decls.len);
    for (decls, 0..) |decl, index| {
        arguments[index] = .{
            .name = decl.name,
            .type = decl.type,
            .meta = decl.meta,
            .default_value = decl.default_value,
            .type_use = try lowerBuiltinTypeUse(resolver, semantic, owner, decl.type, .argument),
        };
    }
    return arguments;
}

fn lowerBuiltinTypeUse(
    resolver: *const TypeResolver,
    semantic: *SemanticTypes,
    owner: []const u8,
    raw: []const u8,
    position: TypePosition,
) !BuiltinTypeUse {
    const resolved = try resolver.resolveForSite(
        raw,
        position,
        .builtin_file,
        diagnostics.Provenance.of(.builtin, owner),
    );
    return .{
        .raw = raw,
        .position = position,
        .semantic_id = try semantic.intern(resolved.ref),
    };
}

fn lowerClassSemanticId(
    semantic: *SemanticTypes,
    resolver: *const TypeResolver,
    owner: []const u8,
    raw: []const u8,
    position: TypePosition,
) !SemanticTypeId {
    const resolved = try resolver.resolveForSite(
        raw,
        position,
        .class_file,
        diagnostics.Provenance.of(.class, owner),
    );
    return semantic.intern(resolved.ref);
}

fn buildBuiltinMembers(
    arena: Allocator,
    resolver: *const TypeResolver,
    semantic: *SemanticTypes,
    class: model.BuiltinClass,
    decls: []const model.MemberOffset,
) ![]const BuiltinMember {
    const members = try arena.alloc(BuiltinMember, decls.len);
    for (decls, 0..) |decl, index| {
        const member_type = builtin_member.classify(decl.meta);
        members[index] = .{
            .name = decl.member,
            .offset = decl.offset,
            .meta = decl.meta,
            .type = member_type,
            .semantic_id = switch (member_type) {
                .builtin => |name| if (resolver.isBuiltin(name))
                    try semantic.intern(.{ .builtin = name })
                else
                    null,
                else => null,
            },
            .doc = if (findBuiltinMemberDoc(class, decl.member)) |doc| doc.description else null,
        };
    }
    return members;
}

fn findBuiltinMemberDoc(class: model.BuiltinClass, name: []const u8) ?model.Member {
    for (class.members) |member| {
        if (std.mem.eql(u8, member.name, name)) return member;
    }
    return null;
}

pub fn internBuiltinMemberType(
    types: *TypePool,
    resolver: *const TypeResolver,
    scope: type_resolver.Scope,
    member: BuiltinMember,
) !?TypeId {
    const name = switch (member.type) {
        .builtin => |name| name,
        else => return null,
    };
    if (!resolver.isBuiltin(name)) return unresolvedBuiltinMember(member);
    const resolved = resolver.resolveFor(name, .argument, scope) catch |err| {
        plan_verify.report("Builtin member meta `{s}` is not a declared builtin", .{member.meta});
        return err;
    };
    if (resolved.ref.builtinName() == null) return unresolvedBuiltinMember(member);
    try verifyProjectionSemantics(&types.semantic, member.semantic_id, resolved.ref);
    return try types.intern(resolved);
}

fn unresolvedBuiltinMember(member: BuiltinMember) error{UnresolvedBuiltinMember} {
    plan_verify.report("Builtin member meta `{s}` is not a declared builtin", .{member.meta});
    return error.UnresolvedBuiltinMember;
}

pub fn projectBuiltinTypeUse(
    types: *TypePool,
    resolver: *const TypeResolver,
    scope: type_resolver.Scope,
    use: BuiltinTypeUse,
) !ProjectedTypeUse {
    return projectClassTypeUse(types, resolver, scope, use.raw, use.position, use.semantic_id);
}

pub fn projectUtilityTypeUse(
    types: *TypePool,
    resolver: *const TypeResolver,
    use: TypeUse,
) !ProjectedTypeUse {
    var resolved = try resolver.resolveFor(use.raw, use.position, .utility_file);
    if (use.scalar) |scalar_value| resolved.zig = scalar_value.public_type;
    try verifyProjectionSemantics(&types.semantic, use.semantic_id, resolved.ref);

    var projected: ProjectedTypeUse = .{
        .type_id = try types.intern(resolved),
        .semantic_id = use.semantic_id,
        .scalar = use.scalar,
    };
    switch (types.semantic.ref(use.semantic_id)) {
        .enum_ref => |info| {
            projected.is_enum = true;
            projected.is_bitfield = info.bitfield;
            projected.bitfield_bits = info.bitfield_bits;
        },
        else => {},
    }
    return projected;
}

pub fn projectClassTypeUse(
    types: *TypePool,
    resolver: *const TypeResolver,
    scope: type_resolver.Scope,
    raw: []const u8,
    position: TypePosition,
    semantic_id: SemanticTypeId,
) !ProjectedTypeUse {
    const resolved = try resolver.resolveFor(raw, position, scope);
    try verifyProjectionSemantics(&types.semantic, semantic_id, resolved.ref);
    var projected: ProjectedTypeUse = .{
        .type_id = try types.intern(resolved),
        .semantic_id = semantic_id,
    };
    switch (types.semantic.ref(semantic_id)) {
        .enum_ref => |info| {
            projected.is_enum = true;
            projected.is_bitfield = info.bitfield;
            projected.bitfield_bits = info.bitfield_bits;
        },
        else => {},
    }
    return projected;
}

fn verifyProjectionSemantics(
    semantic: *const SemanticTypes,
    expected: ?SemanticTypeId,
    resolved: TypeRef,
) !void {
    const id = expected orelse return;
    if (!type_ref.eql(semantic.ref(id), resolved)) {
        plan_verify.report("projected type does not match its lowered semantic type id", .{});
        return error.SemanticProjectionMismatch;
    }
}

pub const Class = struct {
    name: []const u8,

    site: Provenance = .{},

    zig_class_name: []const u8,

    root_prefix: []const u8,

    api_type: ?[]const u8,

    inherits: ?[]const u8,

    docs: ClassDocs,

    path: []const u8,

    is_singleton: bool,

    is_instantiable: bool,

    is_refcounted: bool,

    ancestors: []const []const u8,

    ancestor_indices: []const usize,

    template_ancestry: []const []const u8,

    constants: []const ClassConstant,

    enums: []const ClassEnum,

    properties: []const ClassProperty,

    signals: []const ClassSignal,

    virtuals: []const ClassVirtual,

    methods: []const ClassMethod,

    inherited: InheritedExposure = .{},
};

pub const InheritedExposure = struct {
    constants: []const InheritedRef = &.{},
    properties: []const InheritedRef = &.{},
    signals: []const InheritedRef = &.{},
    virtuals: []const InheritedRef = &.{},
    methods: []const InheritedRef = &.{},
};

pub const InheritedRef = struct {
    ancestor_index: u32,

    member_index: u32,
};

pub fn exposedOwner(classes: []const Class, class: Class, ref: InheritedRef) Class {
    return classes[class.ancestor_indices[ref.ancestor_index]];
}

pub const ClassDocs = struct {
    brief: ?[]const u8 = null,

    description: ?[]const u8 = null,
};

pub const ClassConstant = struct {
    name: []const u8,

    value: i64,

    description: ?[]const u8 = null,
};

pub const ClassEnum = struct {
    name: []const u8,

    zig_name: []const u8,

    is_bitfield: bool = false,

    values: []const GlobalEnumValue = &.{},
};

pub const ClassProperty = struct {
    name: []const u8,

    type: []const u8,

    semantic_id: ?SemanticTypeId = null,

    description: ?[]const u8 = null,

    setter: ?[]const u8 = null,

    getter: ?[]const u8 = null,

    index: ?i64 = null,

    multi_type: bool = false,
};

pub const ClassSignal = struct {
    name: []const u8,

    zig_name: []const u8,

    description: ?[]const u8 = null,

    arguments: []const ClassSignalArgument = &.{},
};

pub const ClassSignalArgument = struct {
    name: []const u8,

    type: []const u8,

    semantic_id: SemanticTypeId,

    meta: ?[]const u8 = null,
};

pub const ClassVirtual = struct {
    name: []const u8,

    zig_name: []const u8,

    description: ?[]const u8 = null,

    required: bool = false,

    hash: u32 = 0,

    is_static: bool = false,

    is_const: bool = false,

    arguments: []const ClassMethodArgument = &.{},

    returns: ClassTypeSpec,
};

pub const ClassMethodArgument = struct {
    name: []const u8,

    type: []const u8,

    semantic_id: SemanticTypeId,

    meta: ?[]const u8 = null,

    default_value: ?[]const u8 = null,
};

pub const ClassTypeSpec = struct {
    type: []const u8 = "void",

    semantic_id: SemanticTypeId,

    meta: ?[]const u8 = null,
};

pub const ClassMethod = struct {
    name: []const u8,

    zig_name: []const u8,

    description: ?[]const u8 = null,

    is_const: bool = false,

    is_vararg: bool = false,

    is_static: bool = false,

    is_virtual: bool = false,

    hash: u32 = 0,

    hash_compatibility: []const u32 = &.{},

    arguments: []const ClassMethodArgument = &.{},

    returns: ClassTypeSpec,
};

fn buildClasses(
    arena: Allocator,
    schema: Schema,
    resolver: *const TypeResolver,
    semantic: *SemanticTypes,
) ![]const Class {
    const infos = resolver.infos;
    const classes = try arena.alloc(Class, infos.len);

    for (infos, 0..) |*info, index| {
        const class = info.class;
        classes[index] = .{
            .name = class.name,
            .site = Provenance.of(.class, class.name),
            .zig_class_name = resolver.zigClassName(class.name),
            .root_prefix = try resolver.rootPrefix(arena, info),
            .api_type = class.api_type,
            .inherits = class.inherits,
            .docs = .{ .brief = class.brief_description, .description = class.description },
            .path = try resolver.path(arena, info),
            .is_singleton = schema.hasSingleton(class.name),
            .is_instantiable = class.is_instantiable,
            .is_refcounted = class.is_refcounted,
            .ancestors = try buildAncestorNames(arena, resolver, info),
            .ancestor_indices = &.{},
            .template_ancestry = &.{},
            .constants = &.{},
            .enums = try buildClassEnums(arena, class),
            .properties = &.{},
            .signals = &.{},
            .virtuals = try buildClassVirtuals(arena, resolver, semantic, info),
            .methods = try buildClassMethods(arena, resolver, semantic, info),
        };
    }

    for (infos, 0..) |*info, index| {
        const ancestor_names = classes[index].ancestors;
        const ancestor_indices = try arena.alloc(usize, ancestor_names.len);
        for (ancestor_names, 0..) |ancestor, ancestor_index| {
            ancestor_indices[ancestor_index] = classIndex(classes, ancestor) orelse {
                plan_verify.report(
                    "Class {s}: ancestor `{s}` is not a declared class",
                    .{ info.class.name, ancestor },
                );
                return error.MissingAncestorClass;
            };
        }
        classes[index].ancestor_indices = ancestor_indices;
        classes[index].template_ancestry = try buildTemplateAncestry(arena, info.class.name, ancestor_names);
        classes[index].constants = try buildClassConstants(arena, info);
        classes[index].properties = try buildClassProperties(arena, resolver, semantic, info);
        classes[index].signals = try buildClassSignals(arena, resolver, semantic, info);
    }

    for (0..classes.len) |index| {
        classes[index].inherited = try buildInheritedExposures(arena, classes, index);
    }
    return classes;
}

fn buildAncestorNames(
    arena: Allocator,
    resolver: *const TypeResolver,
    info: *const type_resolver.Info,
) ![]const []const u8 {
    var ancestors: std.ArrayList([]const u8) = .empty;
    var current = resolver.baseInfo(info);
    while (current) |base| {
        try ancestors.append(arena, base.class.name);
        current = resolver.baseInfo(base);
    }
    return ancestors.toOwnedSlice(arena);
}

fn buildTemplateAncestry(
    arena: Allocator,
    name: []const u8,
    ancestors: []const []const u8,
) ![]const []const u8 {
    const ancestry = try arena.alloc([]const u8, ancestors.len + 1);
    ancestry[0] = name;
    for (ancestors, 0..) |ancestor, index| ancestry[index + 1] = ancestor;
    return ancestry;
}

fn classIndex(classes: []const Class, name: []const u8) ?usize {
    var low: usize = 0;
    var high: usize = classes.len;
    while (low < high) {
        const mid = low + (high - low) / 2;
        switch (std.mem.order(u8, classes[mid].name, name)) {
            .lt => low = mid + 1,
            .gt => high = mid,
            .eq => return mid,
        }
    }
    return null;
}

fn buildClassConstants(
    arena: Allocator,
    info: *const type_resolver.Info,
) ![]const ClassConstant {
    const decls = info.class.constants;
    const constants = try arena.alloc(ClassConstant, decls.len);
    for (decls, 0..) |decl, index| {
        constants[index] = .{
            .name = decl.name,
            .value = decl.value,
            .description = decl.description,
        };
    }
    return constants;
}

fn buildClassProperties(
    arena: Allocator,
    resolver: *const TypeResolver,
    semantic: *SemanticTypes,
    info: *const type_resolver.Info,
) ![]const ClassProperty {
    const decls = info.class.properties;
    const properties = try arena.alloc(ClassProperty, decls.len);
    for (decls, 0..) |decl, index| {
        properties[index] = .{
            .name = decl.name,
            .type = decl.type,
            .semantic_id = if (isMultiTypeProperty(decl.type))
                null
            else
                try lowerClassSemanticId(semantic, resolver, info.class.name, decl.type, .return_value),
            .description = decl.description,
            .setter = decl.setter,
            .getter = decl.getter,
            .index = decl.index,
            .multi_type = isMultiTypeProperty(decl.type),
        };
    }
    return properties;
}

pub fn isMultiTypeProperty(raw: []const u8) bool {
    return std.mem.indexOfScalar(u8, raw, ',') != null;
}

fn buildClassSignals(
    arena: Allocator,
    resolver: *const TypeResolver,
    semantic: *SemanticTypes,
    info: *const type_resolver.Info,
) ![]const ClassSignal {
    const decls = info.class.signals;
    const signals = try arena.alloc(ClassSignal, decls.len);
    for (decls, 0..) |decl, index| {
        signals[index] = try buildClassSignal(arena, resolver, semantic, info.class.name, decl);
    }
    return signals;
}

fn buildClassSignal(
    arena: Allocator,
    resolver: *const TypeResolver,
    semantic: *SemanticTypes,
    owner: []const u8,
    decl: model.ClassSignal,
) !ClassSignal {
    const arguments = try arena.alloc(ClassSignalArgument, decl.arguments.len);
    for (decl.arguments, 0..) |argument, index| {
        arguments[index] = .{
            .name = argument.name,
            .type = argument.type,
            .semantic_id = try lowerClassSemanticId(semantic, resolver, owner, argument.type, .argument),
            .meta = argument.meta,
        };
    }
    return .{
        .name = decl.name,
        .zig_name = try names.pascal(arena, decl.name),
        .description = decl.description,
        .arguments = arguments,
    };
}

fn buildClassVirtuals(
    arena: Allocator,
    resolver: *const TypeResolver,
    semantic: *SemanticTypes,
    info: *const type_resolver.Info,
) ![]const ClassVirtual {
    var virtuals: std.ArrayList(ClassVirtual) = .empty;
    for (info.class.methods) |decl| {
        if (!decl.is_virtual) continue;
        try virtuals.append(arena, try buildClassVirtual(arena, resolver, semantic, info, info.class.name, decl));
    }
    return virtuals.toOwnedSlice(arena);
}

fn buildClassVirtual(
    arena: Allocator,
    resolver: *const TypeResolver,
    semantic: *SemanticTypes,
    info: *const type_resolver.Info,
    owner: []const u8,
    decl: model.ClassMethod,
) !ClassVirtual {
    return .{
        .name = decl.name,
        .zig_name = resolver.virtualName(info, decl.name),
        .description = decl.description,
        .required = decl.is_required,
        .hash = decl.hash,
        .is_static = decl.is_static,
        .is_const = decl.is_const,
        .arguments = try buildClassMethodArguments(arena, resolver, semantic, owner, decl.arguments),
        .returns = try classTypeSpec(resolver, semantic, owner, decl.return_value),
    };
}

fn buildClassMethodArguments(
    arena: Allocator,
    resolver: *const TypeResolver,
    semantic: *SemanticTypes,
    owner: []const u8,
    decls: []const model.Argument,
) ![]const ClassMethodArgument {
    const arguments = try arena.alloc(ClassMethodArgument, decls.len);
    for (decls, 0..) |argument, index| {
        arguments[index] = .{
            .name = argument.name,
            .type = argument.type,
            .semantic_id = try lowerClassSemanticId(semantic, resolver, owner, argument.type, .argument),
            .meta = argument.meta,
            .default_value = argument.default_value,
        };
    }
    return arguments;
}

fn classTypeSpec(
    resolver: *const TypeResolver,
    semantic: *SemanticTypes,
    owner: []const u8,
    decl: ?model.ReturnSpec,
) !ClassTypeSpec {
    const return_value = decl orelse return .{
        .type = "void",
        .semantic_id = try lowerClassSemanticId(semantic, resolver, owner, "void", .return_value),
    };
    return .{
        .type = return_value.type,
        .semantic_id = try lowerClassSemanticId(semantic, resolver, owner, return_value.type, .return_value),
        .meta = return_value.meta,
    };
}

fn buildClassMethods(
    arena: Allocator,
    resolver: *const TypeResolver,
    semantic: *SemanticTypes,
    info: *const type_resolver.Info,
) ![]const ClassMethod {
    var methods: std.ArrayList(ClassMethod) = .empty;
    for (info.class.methods) |decl| {
        if (decl.is_virtual and decl.is_required) continue;
        try methods.append(arena, try buildClassMethod(arena, resolver, semantic, info, info.class.name, decl));
    }
    return methods.toOwnedSlice(arena);
}

fn buildInheritedExposures(
    arena: Allocator,
    classes: []const Class,
    class_index: usize,
) !InheritedExposure {
    const class = classes[class_index];
    return .{
        .constants = try buildInheritedRefs(arena, classes, class, "constants"),
        .properties = try buildInheritedRefs(arena, classes, class, "properties"),
        .signals = try buildInheritedRefs(arena, classes, class, "signals"),
        .virtuals = try buildInheritedRefs(arena, classes, class, "virtuals"),
        .methods = try buildInheritedRefs(arena, classes, class, "methods"),
    };
}

fn buildInheritedRefs(
    arena: Allocator,
    classes: []const Class,
    class: Class,
    comptime surface: []const u8,
) ![]const InheritedRef {
    var refs: std.ArrayList(InheritedRef) = .empty;
    var seen: std.ArrayList([]const u8) = .empty;
    for (@field(class, surface)) |member| try seen.append(arena, member.name);
    for (class.ancestor_indices, 0..) |owner_index, ancestor_index| {
        const owner = classes[owner_index];
        for (@field(owner, surface), 0..) |member, member_index| {
            if (containsName(seen.items, member.name)) continue;
            try seen.append(arena, member.name);
            try refs.append(arena, .{
                .ancestor_index = std.math.cast(u32, ancestor_index) orelse return error.ExposureIndexOverflow,
                .member_index = std.math.cast(u32, member_index) orelse return error.ExposureIndexOverflow,
            });
        }
    }
    return refs.toOwnedSlice(arena);
}

fn buildClassMethod(
    arena: Allocator,
    resolver: *const TypeResolver,
    semantic: *SemanticTypes,
    info: *const type_resolver.Info,
    owner: []const u8,
    decl: model.ClassMethod,
) !ClassMethod {
    return .{
        .name = decl.name,
        .zig_name = try generatedMethodName(arena, resolver, info, decl),
        .description = decl.description,
        .is_const = decl.is_const,
        .is_vararg = decl.is_vararg,
        .is_static = decl.is_static,
        .is_virtual = decl.is_virtual,
        .hash = decl.hash,
        .hash_compatibility = decl.hash_compatibility,
        .arguments = try buildClassMethodArguments(arena, resolver, semantic, owner, decl.arguments),
        .returns = try classTypeSpec(resolver, semantic, owner, decl.return_value),
    };
}

fn generatedMethodName(
    arena: Allocator,
    resolver: *const TypeResolver,
    info: *const type_resolver.Info,
    decl: model.ClassMethod,
) ![]const u8 {
    if (decl.is_virtual) return resolver.virtualName(info, decl.name);
    return names.camel(arena, decl.name);
}

fn buildClassEnums(arena: Allocator, class: *const model.Class) ![]const ClassEnum {
    const enums = try arena.alloc(ClassEnum, class.enums.len);
    for (class.enums, 0..) |decl, index| {
        enums[index] = try buildClassEnum(arena, decl);
    }
    return enums;
}

fn buildClassEnum(arena: Allocator, decl: model.GlobalEnum) !ClassEnum {
    const values = try arena.alloc(GlobalEnumValue, decl.values.len);
    for (decl.values, 0..) |value, index| {
        values[index] = .{
            .name = value.name,
            .value = value.value,
            .description = value.description,
        };
    }
    return .{
        .name = decl.name,
        .zig_name = try names.pascal(arena, decl.name),
        .is_bitfield = decl.is_bitfield,
        .values = values,
    };
}

fn containsName(names_list: []const []const u8, name: []const u8) bool {
    for (names_list) |existing| {
        if (std.mem.eql(u8, existing, name)) return true;
    }
    return false;
}

fn buildGlobals(
    arena: Allocator,
    constants: []const model.GlobalConstant,
    enums: []const model.GlobalEnum,
) !Globals {
    const planned_constants = try arena.alloc(GlobalConstant, constants.len);
    for (constants, 0..) |decl, index| {
        planned_constants[index] = .{
            .name = decl.name,
            .value = decl.value,
            .description = decl.description,
        };
    }

    const planned_enums = try arena.alloc(GlobalEnum, enums.len);
    for (enums, 0..) |decl, index| {
        const values = try arena.alloc(GlobalEnumValue, decl.values.len);
        for (decl.values, 0..) |value, value_index| {
            values[value_index] = .{
                .name = value.name,
                .value = value.value,
                .description = value.description,
            };
        }
        planned_enums[index] = .{
            .name = decl.name,
            .is_bitfield = decl.is_bitfield,
            .values = values,
        };
    }
    return .{ .constants = planned_constants, .enums = planned_enums };
}

fn buildNativeStructures(
    arena: Allocator,
    schema: Schema,
    resolver: *const TypeResolver,
    semantic: *SemanticTypes,
) ![]const NativeStructure {
    const structures = try arena.alloc(NativeStructure, schema.native_structures.len);
    for (schema.native_structures, 0..) |decl, index| {
        structures[index] = .{
            .name = decl.name,
            .members = try buildNativeMembers(arena, schema, resolver, semantic, decl.format),
        };
    }
    return structures;
}

fn buildNativeMembers(
    arena: Allocator,
    schema: Schema,
    resolver: *const TypeResolver,
    semantic: *SemanticTypes,
    format: []const u8,
) ![]const NativeMember {
    var members: std.ArrayList(NativeMember) = .empty;
    var split = std.mem.splitScalar(u8, format, ';');
    while (split.next()) |text| {
        const decl = parseNativeMember(text) orelse continue;
        const member_type = try classifyNativeMember(schema, resolver, decl);
        try members.append(arena, .{
            .name = decl.name,
            .type = member_type,
            .semantic_id = try semantic.intern(nativeMemberRef(member_type)),
            .array_len = decl.array_len,
        });
    }
    return members.toOwnedSlice(arena);
}

fn nativeMemberRef(member_type: NativeMemberType) TypeRef {
    return switch (member_type) {
        .class => |class| .{ .class_ptr = .{ .name = class.name, .nullable = false } },
        .builtin => |name| if (std.mem.eql(u8, name, "Variant"))
            .variant
        else
            .{ .builtin = name },
        .native_structure => |name| .{ .native_structure = name },
        .class_enum => |enum_ref| .{ .enum_ref = .{
            .owner = enum_ref.class.name,
            .name = enum_ref.name,
        } },
        .primitive => |zig| .{ .native_primitive = zig },
        .real_t => .floatValue,
        .object_id => .object_id,
    };
}

pub fn countNativeMembers(format: []const u8) usize {
    var count: usize = 0;
    var split = std.mem.splitScalar(u8, format, ';');
    while (split.next()) |text| {
        if (parseNativeMember(text) != null) count += 1;
    }
    return count;
}

fn classifyNativeMember(
    schema: Schema,
    resolver: *const TypeResolver,
    decl: NativeMemberDecl,
) !NativeMemberType {
    if (decl.pointer) {
        if (resolver.get(decl.raw_type)) |info| return .{ .class = info.class };
        if (isNativeBuiltin(schema, decl.raw_type)) return .{ .builtin = decl.raw_type };
        plan_verify.report(
            "Unknown native structure member type `{s}` for `{s}`",
            .{ decl.raw_type, decl.name },
        );
        return error.UnknownNativeMemberType;
    }

    if (std.mem.eql(u8, decl.raw_type, "real_t")) return .real_t;
    if (nativePrimitiveType(decl.raw_type)) |zig| return .{ .primitive = zig };
    if (std.mem.eql(u8, decl.raw_type, "ObjectID")) return .object_id;
    if (schema.hasNativeStructure(decl.raw_type)) return .{ .native_structure = decl.raw_type };
    if (std.mem.indexOf(u8, decl.raw_type, "::")) |separator| {
        const class_name = decl.raw_type[0..separator];
        const enum_name = decl.raw_type[separator + 2 ..];
        if (resolver.get(class_name)) |info| {
            return .{ .class_enum = .{ .class = info.class, .name = enum_name } };
        }
    }
    if (isNativeBuiltin(schema, decl.raw_type)) return .{ .builtin = decl.raw_type };

    plan_verify.report(
        "Unknown native structure member type `{s}` for `{s}`",
        .{ decl.raw_type, decl.name },
    );
    return error.UnknownNativeMemberType;
}

fn isNativeBuiltin(schema: Schema, raw_type: []const u8) bool {
    return schema.hasBuiltin(raw_type) or
        type_rules.isVariantName(raw_type) or
        std.mem.eql(u8, raw_type, "Object");
}

const NativeMemberDecl = struct {
    name: []const u8,
    raw_type: []const u8,
    pointer: bool,
    array_len: ?usize = null,
};

fn parseNativeMember(input: []const u8) ?NativeMemberDecl {
    var text = std.mem.trim(u8, input, " \r\n");
    if (text.len == 0) return null;
    if (std.mem.indexOfScalar(u8, text, '=')) |equals| {
        text = std.mem.trim(u8, text[0..equals], " ");
    }

    var array_len: ?usize = null;
    if (std.mem.endsWith(u8, text, "]")) {
        if (std.mem.lastIndexOfScalar(u8, text, '[')) |open| {
            const digits = text[open + 1 .. text.len - 1];
            if (std.fmt.parseInt(usize, digits, 10)) |length| {
                array_len = length;
                text = std.mem.trim(u8, text[0..open], " ");
            } else |_| {}
        }
    }

    if (std.mem.indexOfScalar(u8, text, '*')) |star| {
        const raw_type = std.mem.trim(u8, text[0..star], " ");
        const name = std.mem.trim(u8, text[star + 1 ..], " ");
        if (raw_type.len == 0 or name.len == 0) return null;
        return .{ .name = name, .raw_type = raw_type, .pointer = true, .array_len = array_len };
    }

    const space = std.mem.lastIndexOfScalar(u8, text, ' ') orelse return null;
    const raw_type = std.mem.trim(u8, text[0..space], " ");
    const name = std.mem.trim(u8, text[space + 1 ..], " ");
    if (raw_type.len == 0 or name.len == 0) return null;
    return .{ .name = name, .raw_type = raw_type, .pointer = false, .array_len = array_len };
}

fn nativePrimitiveType(raw_type: []const u8) ?[]const u8 {
    const primitives = .{
        .{ "bool", "bool" },
        .{ "char", "u8" },
        .{ "double", "f64" },
        .{ "float", "f32" },
        .{ "int", "i32" },
        .{ "int8_t", "i8" },
        .{ "int16_t", "i16" },
        .{ "int32_t", "i32" },
        .{ "int64_t", "i64" },
        .{ "uint8_t", "u8" },
        .{ "uint16_t", "u16" },
        .{ "uint32_t", "u32" },
        .{ "uint64_t", "u64" },
        .{ "uintptr_t", "usize" },
        .{ "void", "anyopaque" },
    };
    inline for (primitives) |entry| {
        if (std.mem.eql(u8, raw_type, entry[0])) return entry[1];
    }
    return null;
}

fn buildSingletons(
    arena: Allocator,
    resolver: *const TypeResolver,
    decls: []const model.Singleton,
) ![]const Singleton {
    var planned: std.ArrayList(Singleton) = .empty;
    for (decls) |decl| {
        const info = resolver.get(decl.type) orelse {
            plan_verify.report("Singleton {s} has unknown type {s}", .{ decl.name, decl.type });
            return error.UnknownSingletonType;
        };
        try planned.append(arena, .{ .name = decl.name, .class = info.class });
    }
    return planned.toOwnedSlice(arena);
}

fn buildUtilityFunctions(
    arena: Allocator,
    semantic: *SemanticTypes,
    resolver: *const TypeResolver,
    decls: []const model.UtilityFunction,
) ![]const UtilityFunction {
    const functions = try arena.alloc(UtilityFunction, decls.len);
    for (decls, 0..) |decl, index| {
        const arguments = try arena.alloc(UtilityArgument, decl.arguments.len);
        for (decl.arguments, 0..) |argument, argument_index| {
            arguments[argument_index] = .{
                .name = argument.name,
                .type_use = try lowerUtilityTypeUse(semantic, resolver, decl.name, argument.type, .argument),
            };
        }
        functions[index] = .{
            .name = decl.name,
            .description = decl.description,
            .category = decl.category,
            .is_vararg = decl.is_vararg,
            .hash = decl.hash,
            .hash_compatibility = decl.hash_compatibility,
            .arguments = arguments,
            .returns = try lowerUtilityTypeUse(
                semantic,
                resolver,
                decl.name,
                decl.return_type orelse "void",
                .return_value,
            ),
        };
    }
    return functions;
}

fn lowerUtilityTypeUse(
    semantic: *SemanticTypes,
    resolver: *const TypeResolver,
    owner: []const u8,
    raw: []const u8,
    position: TypePosition,
) !TypeUse {
    const resolved = try resolver.resolveForSite(
        raw,
        position,
        .utility_file,
        diagnostics.Provenance.of(.utility_function, owner),
    );
    return .{
        .raw = raw,
        .position = position,
        .semantic_id = try semantic.intern(resolved.ref),
        .scalar = abi.utilityScalar(raw, resolver.real_type),
    };
}

test "native member declarations parse and count" {
    const format = "const void* p_binding; uint32_t version; ObjectID id = 0; MyStruct* p_next;";
    try std.testing.expectEqual(@as(usize, 4), countNativeMembers(format));
    const parsed = parseNativeMember("uint32_t version").?;
    try std.testing.expectEqualStrings("version", parsed.name);
    try std.testing.expectEqualStrings("uint32_t", parsed.raw_type);
    try std.testing.expect(!parsed.pointer);
    try std.testing.expectEqual(@as(?usize, null), parsed.array_len);
}

test "builtins lower in catalog order with layout facts" {
    const src =
        \\{
        \\  "header": { "version_major": 4, "version_minor": 8, "precision": "single" },
        \\  "builtin_class_sizes": [
        \\    {
        \\      "build_configuration": "float_32",
        \\      "sizes": [
        \\        { "name": "Vector2", "size": 8 },
        \\        { "name": "Vector3", "size": 12 },
        \\        { "name": "AABB", "size": 24 },
        \\        { "name": "String", "size": 8 }
        \\      ]
        \\    }
        \\  ],
        \\  "builtin_class_member_offsets": [
        \\    {
        \\      "build_configuration": "float_32",
        \\      "classes": [
        \\        {
        \\          "name": "Vector2",
        \\          "members": [
        \\            { "member": "x", "offset": 0, "meta": "float" },
        \\            { "member": "y", "offset": 4, "meta": "float" }
        \\          ]
        \\        },
        \\        {
        \\          "name": "AABB",
        \\          "members": [
        \\            { "member": "position", "offset": 0, "meta": "Vector3" },
        \\            { "member": "size", "offset": 12, "meta": "Vector3" }
        \\          ]
        \\        }
        \\      ]
        \\    }
        \\  ],
        \\  "builtin_classes": [
        \\    { "name": "bool" },
        \\    { "name": "Vector2" },
        \\    { "name": "Vector3" },
        \\    { "name": "AABB", "members": [{ "name": "position", "type": "Vector3", "description": "Origin." }] },
        \\    { "name": "String" }
        \\  ]
        \\}
    ;

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const parsed = try Schema.parse(arena, src);
    const catalog = try builtin_catalog.collect(arena, parsed.value, .float_32);
    const resolver = try TypeResolver.init(arena, parsed.value, "f32", try builtin_catalog.names(arena, catalog));
    var types: TypePool = .init(arena);

    const shared = try lower(arena, parsed.value, .float_32, catalog, &resolver, &types.semantic);

    try std.testing.expectEqual(@as(usize, 4), shared.builtins.len);
    try std.testing.expectEqualStrings("Vector2", shared.builtins[0].name);
    try std.testing.expectEqualStrings("Vector3", shared.builtins[1].name);
    try std.testing.expectEqualStrings("AABB", shared.builtins[2].name);
    try std.testing.expectEqualStrings("String", shared.builtins[3].name);

    const vector2 = shared.builtins[0];
    try std.testing.expectEqual(@as(usize, 8), vector2.size);
    try std.testing.expectEqual(@as(usize, 4), vector2.alignment);
    try std.testing.expect(!vector2.is_opaque);
    try std.testing.expectEqual(@as(usize, 2), vector2.members.len);
    try std.testing.expectEqual(std.meta.Tag(builtin_member.Type).f32, std.meta.activeTag(vector2.members[0].type));
    try std.testing.expectEqual(@as(usize, 4), vector2.members[1].offset);

    const aabb = shared.builtins[2];
    try std.testing.expectEqual(@as(usize, 24), aabb.size);
    try std.testing.expect(!aabb.is_opaque);
    try std.testing.expectEqual(@as(usize, 2), aabb.members.len);
    try std.testing.expectEqualStrings("position", aabb.members[0].name);
    switch (aabb.members[0].type) {
        .builtin => |name| try std.testing.expectEqualStrings("Vector3", name),
        else => return error.ExpectedBuiltinMember,
    }
    try std.testing.expectEqualStrings("Origin.", aabb.members[0].doc.?);

    const string = shared.builtins[3];
    try std.testing.expectEqual(@as(usize, 8), string.size);
    try std.testing.expect(string.is_opaque);
    try std.testing.expectEqual(@as(usize, 0), string.members.len);
}

test "builtin member types project per backend spelling scope" {
    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var types: TypePool = .init(arena);

    const resolver = try TypeResolver.init(
        arena,
        .{},
        "f64",
        &.{ "Vector2", "Vector2i", "Vector3", "Vector4", "Basis" },
    );

    const Case = struct {
        meta: []const u8,
        builtin_file: ?[]const u8,
        utility_file: ?[]const u8,
    };
    const cases = [_]Case{
        .{ .meta = "float", .builtin_file = null, .utility_file = null },
        .{ .meta = "double", .builtin_file = null, .utility_file = null },
        .{ .meta = "int32", .builtin_file = null, .utility_file = null },
        .{ .meta = "int64", .builtin_file = null, .utility_file = null },
        .{ .meta = "bool", .builtin_file = null, .utility_file = null },
        .{ .meta = "Vector2", .builtin_file = "Vector2", .utility_file = "builtins.Vector2" },
        .{ .meta = "Vector3", .builtin_file = "Vector3", .utility_file = "builtins.Vector3" },
        .{ .meta = "Basis", .builtin_file = "Basis", .utility_file = "builtins.Basis" },
    };
    for (cases) |case| {
        const semantic_id: ?SemanticTypeId = if (case.builtin_file == null)
            null
        else
            try types.semantic.intern(.{ .builtin = case.meta });
        const member: BuiltinMember = .{
            .name = "value",
            .offset = 0,
            .meta = case.meta,
            .type = builtin_member.classify(case.meta),
            .semantic_id = semantic_id,
        };
        if (case.builtin_file) |expected| {
            const type_id = (try internBuiltinMemberType(&types, &resolver, .builtin_file, member)).?;
            try std.testing.expectEqualStrings(expected, types.resolved(type_id).zig);
        } else {
            try std.testing.expect((try internBuiltinMemberType(&types, &resolver, .builtin_file, member)) == null);
        }
        if (case.utility_file) |expected| {
            const type_id = (try internBuiltinMemberType(&types, &resolver, .utility_file, member)).?;
            try std.testing.expectEqualStrings(expected, types.resolved(type_id).zig);
        } else {
            try std.testing.expect((try internBuiltinMemberType(&types, &resolver, .utility_file, member)) == null);
        }
    }

    try std.testing.expectEqual(@as(usize, 3), types.semantic.len());

    const unknown: BuiltinMember = .{
        .name = "value",
        .offset = 0,
        .meta = "int16",
        .type = builtin_member.classify("int16"),
    };
    try std.testing.expectError(
        error.UnresolvedBuiltinMember,
        internBuiltinMemberType(&types, &resolver, .builtin_file, unknown),
    );
}

test "builtin signatures lower once with resolved semantic uses" {
    const src =
        \\{
        \\  "header": { "version_major": 4, "version_minor": 8, "precision": "single" },
        \\  "builtin_class_sizes": [
        \\    {
        \\      "build_configuration": "float_32",
        \\      "sizes": [
        \\        { "name": "Vector2", "size": 8 },
        \\        { "name": "Vector3", "size": 12 },
        \\        { "name": "AABB", "size": 24 }
        \\      ]
        \\    }
        \\  ],
        \\  "builtin_classes": [
        \\    {
        \\      "name": "Vector2",
        \\      "methods": [
        \\        { "name": "dot", "return_type": "float", "arguments": [{ "name": "p_with", "type": "Vector2" }] },
        \\        { "name": "normalized", "return_type": "Vector2" },
        \\        { "name": "get_base", "return_type": "Object*" },
        \\        {
        \\          "name": "call",
        \\          "return_type": "void",
        \\          "is_vararg": true,
        \\          "arguments": [{ "name": "p_level", "type": "int", "default_value": "0" }]
        \\        }
        \\      ]
        \\    },
        \\    { "name": "Vector3" },
        \\    {
        \\      "name": "AABB",
        \\      "constructors": [
        \\        {
        \\          "index": 0,
        \\          "arguments": [
        \\            { "name": "p_position", "type": "Vector3" },
        \\            { "name": "p_owner", "type": "Object*" }
        \\          ]
        \\        }
        \\      ],
        \\      "operators": [{ "name": "+", "right_type": "AABB", "return_type": "AABB" }]
        \\    }
        \\  ],
        \\  "classes": [{ "name": "Object" }]
        \\}
    ;

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const parsed = try Schema.parse(arena, src);
    const catalog = try builtin_catalog.collect(arena, parsed.value, .float_32);
    const resolver = try TypeResolver.init(arena, parsed.value, "f32", try builtin_catalog.names(arena, catalog));
    var types: TypePool = .init(arena);
    const shared = try lower(arena, parsed.value, .float_32, catalog, &resolver, &types.semantic);

    try std.testing.expectEqual(@as(usize, 3), shared.builtins.len);
    const vector2 = shared.builtins[0];
    try std.testing.expectEqual(@as(usize, 4), vector2.methods.len);

    const dot = vector2.methods[0];
    try std.testing.expectEqualStrings("dot", dot.name);
    try std.testing.expect(!dot.is_vararg);
    try std.testing.expectEqual(TypePosition.return_value, dot.returns.position);
    try std.testing.expectEqual(std.meta.Tag(TypeRef).floatValue, std.meta.activeTag(types.semantic.ref(dot.returns.semantic_id)));
    try std.testing.expectEqual(TypePosition.argument, dot.arguments[0].type_use.position);
    switch (types.semantic.ref(dot.arguments[0].type_use.semantic_id)) {
        .builtin => |name| try std.testing.expectEqualStrings("Vector2", name),
        else => return error.ExpectedBuiltinArgument,
    }

    switch (types.semantic.ref(vector2.methods[2].returns.semantic_id)) {
        .class_ptr => |info| {
            try std.testing.expectEqualStrings("Object", info.name);
            try std.testing.expect(info.nullable);
        },
        else => return error.ExpectedClassPtrReturn,
    }

    const call = vector2.methods[3];
    try std.testing.expect(call.is_vararg);
    try std.testing.expectEqual(std.meta.Tag(TypeRef).void, std.meta.activeTag(types.semantic.ref(call.returns.semantic_id)));

    const aabb = shared.builtins[2];
    try std.testing.expectEqual(@as(usize, 1), aabb.constructors.len);
    const constructor = aabb.constructors[0];
    try std.testing.expectEqual(@as(usize, 2), constructor.arguments.len);
    switch (types.semantic.ref(constructor.arguments[0].type_use.semantic_id)) {
        .builtin => |name| try std.testing.expectEqualStrings("Vector3", name),
        else => return error.ExpectedBuiltinArgument,
    }
    switch (types.semantic.ref(constructor.arguments[1].type_use.semantic_id)) {
        .class_ptr => |info| try std.testing.expect(!info.nullable),
        else => return error.ExpectedClassPtrArgument,
    }

    try std.testing.expectEqual(@as(usize, 1), aabb.operators.len);
    const addition = aabb.operators[0];
    switch (types.semantic.ref(addition.returns.semantic_id)) {
        .builtin => |name| try std.testing.expectEqualStrings("AABB", name),
        else => return error.ExpectedBuiltinReturn,
    }
    switch (types.semantic.ref(addition.right.?.semantic_id)) {
        .builtin => |name| try std.testing.expectEqualStrings("AABB", name),
        else => return error.ExpectedBuiltinOperand,
    }

    const semantic_len_before = types.semantic.len();
    const pool_len_before = types.len();
    const builtin_use = try projectBuiltinTypeUse(&types, &resolver, .builtin_file, dot.arguments[0].type_use);
    const utility_use = try projectBuiltinTypeUse(&types, &resolver, .utility_file, dot.arguments[0].type_use);
    try std.testing.expectEqualStrings("Vector2", types.resolved(builtin_use.type_id).zig);
    try std.testing.expectEqualStrings("builtins.Vector2", types.resolved(utility_use.type_id).zig);
    try std.testing.expect(builtin_use.type_id != utility_use.type_id);
    try std.testing.expect(std.meta.eql(
        types.resolved(builtin_use.type_id).ref,
        types.resolved(utility_use.type_id).ref,
    ));

    try std.testing.expectEqual(dot.arguments[0].type_use.semantic_id, builtin_use.semantic_id);
    try std.testing.expectEqual(builtin_use.semantic_id, utility_use.semantic_id);
    try std.testing.expectEqual(semantic_len_before, types.semantic.len());
    try std.testing.expectEqual(pool_len_before + 2, types.len());

    const return_use = try projectBuiltinTypeUse(&types, &resolver, .builtin_file, vector2.methods[2].returns);
    try std.testing.expectEqualStrings("?*classes.Object", types.resolved(return_use.type_id).zig);
    try std.testing.expect(types.resolved(return_use.type_id).use_classes);
}

fn expectExposure(ref: InheritedRef, member_index: u32) !void {
    try std.testing.expectEqual(@as(u32, 0), ref.ancestor_index);
    try std.testing.expectEqual(member_index, ref.member_index);
}

test "classes lower once in resolver order with inherited shell facts" {
    const src =
        \\{
        \\  "header": { "version_major": 4, "version_minor": 8, "precision": "single" },
        \\  "classes": [
        \\    {
        \\      "name": "Base",
        \\      "api_type": "core",
        \\      "brief_description": "Base docs.",
        \\      "is_instantiable": true,
        \\      "constants": [{ "name": "VALUE", "value": 1 }],
        \\      "enums": [{ "name": "Mode", "values": [{ "name": "MODE_A", "value": 0 }] }],
        \\      "properties": [
        \\        { "name": "base_value", "type": "int" },
        \\        { "name": "base_multi", "type": "Base,-Child" }
        \\      ],
        \\      "signals": [
        \\        { "name": "ready", "description": "Base ready." },
        \\        { "name": "base_only" }
        \\      ],
        \\      "methods": [
        \\        { "name": "_init", "is_virtual": true, "hash": 1, "return_value": { "type": "void" } },
        \\        { "name": "get_value", "hash": 2, "return_value": { "type": "int" } },
        \\        { "name": "_notification", "is_virtual": true, "is_required": true, "hash": 3, "return_value": { "type": "void" } }
        \\      ]
        \\    },
        \\    {
        \\      "name": "Child",
        \\      "inherits": "Base",
        \\      "brief_description": "Child docs.",
        \\      "constants": [
        \\        { "name": "OWN", "value": 2 },
        \\        { "name": "VALUE", "value": 3 }
        \\      ],
        \\      "properties": [
        \\        { "name": "child_index", "type": "int" },
        \\        { "name": "base_value", "type": "float" }
        \\      ],
        \\      "signals": [
        \\        {
        \\          "name": "ready",
        \\          "arguments": [{ "name": "p_value", "type": "int" }]
        \\        },
        \\        { "name": "child_ready" }
        \\      ],
        \\      "methods": [
        \\        { "name": "_notification", "is_virtual": true, "hash": 4, "return_value": { "type": "void" } },
        \\        { "name": "_process", "is_virtual": true, "hash": 5, "arguments": [{ "name": "p_delta", "type": "float" }] },
        \\        { "name": "call_it", "is_vararg": true, "hash": 6, "arguments": [{ "name": "p_arg", "type": "int" }] }
        \\      ]
        \\    },
        \\    { "name": "Other" }
        \\  ],
        \\  "singletons": [{ "name": "BaseSingleton", "type": "Base" }]
        \\}
    ;

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const parsed = try Schema.parse(arena, src);
    var types: TypePool = .init(arena);
    const resolver = try TypeResolver.init(arena, parsed.value, "f32", &.{});
    const shared = try lower(arena, parsed.value, .float_32, &.{}, &resolver, &types.semantic);

    try std.testing.expectEqual(@as(usize, 3), shared.classes.len);
    try std.testing.expectEqualStrings("Base", shared.classes[0].name);
    try std.testing.expectEqualStrings("Child", shared.classes[1].name);
    try std.testing.expectEqualStrings("Other", shared.classes[2].name);

    const base = shared.classes[0];
    try std.testing.expectEqualStrings("core", base.api_type.?);
    try std.testing.expectEqualStrings("Base docs.", base.docs.brief.?);
    try std.testing.expectEqual(@as(?[]const u8, null), base.inherits);
    try std.testing.expect(base.is_singleton);
    try std.testing.expect(base.is_instantiable);
    try std.testing.expect(!base.is_refcounted);
    try std.testing.expectEqualStrings("Base", base.zig_class_name);
    try std.testing.expectEqualStrings("../../", base.root_prefix);
    try std.testing.expectEqualStrings("classes/core/base.zig", base.path);
    try std.testing.expectEqual(@as(usize, 0), base.ancestors.len);
    try std.testing.expectEqual(@as(usize, 1), base.template_ancestry.len);
    try std.testing.expectEqual(@as(usize, 1), base.constants.len);
    try std.testing.expectEqualStrings("VALUE", base.constants[0].name);
    try std.testing.expectEqual(@as(i64, 1), base.constants[0].value);
    try std.testing.expectEqual(@as(usize, 1), base.enums.len);
    try std.testing.expectEqualStrings("Mode", base.enums[0].name);
    try std.testing.expectEqualStrings("Mode", base.enums[0].zig_name);
    try std.testing.expectEqual(@as(usize, 2), base.properties.len);
    try std.testing.expectEqualStrings("base_value", base.properties[0].name);
    try std.testing.expect(!base.properties[0].multi_type);
    try std.testing.expectEqual(
        std.meta.Tag(TypeRef).integer,
        std.meta.activeTag(types.semantic.ref(base.properties[0].semantic_id.?)),
    );
    try std.testing.expectEqualStrings("base_multi", base.properties[1].name);
    try std.testing.expect(base.properties[1].multi_type);

    try std.testing.expect(base.properties[1].semantic_id == null);
    try std.testing.expectEqual(@as(usize, 2), base.signals.len);
    try std.testing.expectEqualStrings("ready", base.signals[0].name);
    try std.testing.expectEqualStrings("Ready", base.signals[0].zig_name);
    try std.testing.expectEqualStrings("Base ready.", base.signals[0].description.?);

    try std.testing.expectEqual(std.meta.Tag(TypeRef).void, std.meta.activeTag(
        types.semantic.ref(base.virtuals[0].returns.semantic_id),
    ));
    try std.testing.expectEqualStrings("base_only", base.signals[1].name);
    try std.testing.expectEqualStrings("BaseOnly", base.signals[1].zig_name);

    try std.testing.expectEqual(@as(usize, 2), base.virtuals.len);
    try std.testing.expectEqualStrings("_init", base.virtuals[0].name);
    try std.testing.expectEqualStrings("_init", base.virtuals[0].zig_name);
    try std.testing.expect(!base.virtuals[0].required);
    try std.testing.expectEqualStrings("_notification", base.virtuals[1].name);
    try std.testing.expect(base.virtuals[1].required);
    try std.testing.expectEqual(@as(usize, 2), base.methods.len);
    try std.testing.expectEqualStrings("_init", base.methods[0].name);
    try std.testing.expectEqualStrings("_init", base.methods[0].zig_name);
    try std.testing.expectEqualStrings("get_value", base.methods[1].name);
    try std.testing.expectEqualStrings("getValue", base.methods[1].zig_name);

    try std.testing.expectEqual(@as(usize, 0), base.inherited.constants.len);
    try std.testing.expectEqual(@as(usize, 0), base.inherited.properties.len);
    try std.testing.expectEqual(@as(usize, 0), base.inherited.signals.len);
    try std.testing.expectEqual(@as(usize, 0), base.inherited.virtuals.len);
    try std.testing.expectEqual(@as(usize, 0), base.inherited.methods.len);

    const child = shared.classes[1];
    try std.testing.expectEqualStrings("Base", child.inherits.?);
    try std.testing.expectEqual(@as(usize, 1), child.ancestors.len);
    try std.testing.expectEqualStrings("Base", child.ancestors[0]);
    try std.testing.expectEqual(@as(usize, 1), child.ancestor_indices.len);
    try std.testing.expectEqual(@as(usize, 0), child.ancestor_indices[0]);
    try std.testing.expectEqual(@as(usize, 2), child.template_ancestry.len);
    try std.testing.expectEqualStrings("Child", child.template_ancestry[0]);
    try std.testing.expectEqualStrings("Base", child.template_ancestry[1]);
    try std.testing.expectEqualStrings("classes/child.zig", child.path);
    try std.testing.expectEqualStrings("../", child.root_prefix);
    try std.testing.expectEqual(@as(usize, 2), child.constants.len);
    try std.testing.expectEqualStrings("OWN", child.constants[0].name);
    try std.testing.expectEqualStrings("VALUE", child.constants[1].name);
    try std.testing.expectEqual(@as(i64, 3), child.constants[1].value);

    try std.testing.expectEqual(@as(usize, 0), child.inherited.constants.len);
    try std.testing.expectEqual(@as(usize, 0), child.enums.len);

    try std.testing.expectEqual(@as(usize, 2), child.properties.len);
    try std.testing.expectEqualStrings("child_index", child.properties[0].name);
    try std.testing.expectEqual(std.meta.Tag(TypeRef).integer, std.meta.activeTag(
        types.semantic.ref(child.properties[0].semantic_id.?),
    ));
    try std.testing.expectEqualStrings("base_value", child.properties[1].name);
    try std.testing.expectEqualStrings("float", child.properties[1].type);
    try std.testing.expectEqual(@as(usize, 1), child.inherited.properties.len);
    try expectExposure(child.inherited.properties[0], 1);
    try std.testing.expectEqualStrings("base_multi", base.properties[1].name);
    try std.testing.expect(base.properties[1].multi_type);
    try std.testing.expectEqual(@as(usize, 2), child.signals.len);
    try std.testing.expectEqualStrings("ready", child.signals[0].name);
    try std.testing.expectEqualStrings("Ready", child.signals[0].zig_name);

    try std.testing.expectEqual(@as(usize, 1), child.signals[0].arguments.len);
    try std.testing.expectEqual(std.meta.Tag(TypeRef).integer, std.meta.activeTag(
        types.semantic.ref(child.signals[0].arguments[0].semantic_id),
    ));
    try std.testing.expectEqual(@as(usize, 1), child.inherited.signals.len);
    try expectExposure(child.inherited.signals[0], 1);
    try std.testing.expectEqualStrings("base_only", base.signals[1].name);
    try std.testing.expectEqual(@as(usize, 1), child.methods[2].arguments.len);
    try std.testing.expectEqual(std.meta.Tag(TypeRef).integer, std.meta.activeTag(
        types.semantic.ref(child.methods[2].arguments[0].semantic_id),
    ));

    const projected_int = try projectClassTypeUse(
        &types,
        &resolver,
        .class_file,
        child.methods[2].arguments[0].type,
        .argument,
        child.methods[2].arguments[0].semantic_id,
    );
    try std.testing.expectEqualStrings("i64", types.resolved(projected_int.type_id).zig);

    try std.testing.expectError(
        error.SemanticProjectionMismatch,
        projectClassTypeUse(
            &types,
            &resolver,
            .class_file,
            "float",
            .argument,
            child.methods[2].arguments[0].semantic_id,
        ),
    );
    try std.testing.expectEqualStrings("child_ready", child.signals[1].name);
    try std.testing.expectEqualStrings("ChildReady", child.signals[1].zig_name);
    try std.testing.expectEqualStrings("BaseOnly", base.signals[1].zig_name);

    try std.testing.expectEqual(@as(usize, 2), child.virtuals.len);
    try std.testing.expectEqualStrings("_notification", child.virtuals[0].name);
    try std.testing.expect(!child.virtuals[0].required);
    try std.testing.expectEqualStrings("_process", child.virtuals[1].name);
    try std.testing.expectEqualStrings("_process", child.virtuals[1].zig_name);
    try std.testing.expect(!child.virtuals[1].required);
    try std.testing.expectEqual(@as(usize, 1), child.inherited.virtuals.len);
    try expectExposure(child.inherited.virtuals[0], 0);
    try std.testing.expectEqualStrings("_init", base.virtuals[0].name);

    try std.testing.expectEqual(@as(usize, 3), child.methods.len);
    try std.testing.expectEqualStrings("_notification", child.methods[0].name);
    try std.testing.expectEqualStrings("_notification", child.methods[0].zig_name);
    try std.testing.expectEqualStrings("_process", child.methods[1].name);
    try std.testing.expectEqualStrings("call_it", child.methods[2].name);
    try std.testing.expectEqualStrings("callIt", child.methods[2].zig_name);
    try std.testing.expectEqual(@as(usize, 2), child.inherited.methods.len);
    try expectExposure(child.inherited.methods[0], 0);
    try expectExposure(child.inherited.methods[1], 1);
    try std.testing.expectEqualStrings("_init", base.methods[0].name);
    try std.testing.expectEqualStrings("get_value", base.methods[1].name);

    const other = shared.classes[2];
    try std.testing.expect(!other.is_singleton);
    try std.testing.expectEqual(@as(?[]const u8, null), other.api_type);
    try std.testing.expectEqual(@as(usize, 0), other.ancestors.len);
    try std.testing.expectEqual(@as(usize, 0), other.constants.len);
    try std.testing.expectEqual(@as(usize, 0), other.properties.len);
    try std.testing.expectEqual(@as(usize, 0), other.signals.len);
    try std.testing.expectEqual(@as(usize, 0), other.virtuals.len);
    try std.testing.expectEqual(@as(usize, 0), other.methods.len);
    try std.testing.expectEqual(@as(usize, 0), other.inherited.constants.len);
    try std.testing.expectEqual(@as(usize, 0), other.inherited.properties.len);
    try std.testing.expectEqual(@as(usize, 0), other.inherited.signals.len);
    try std.testing.expectEqual(@as(usize, 0), other.inherited.virtuals.len);
    try std.testing.expectEqual(@as(usize, 0), other.inherited.methods.len);
}

test "distinct lowered references match the semantic table count" {
    const src =
        \\{
        \\  "header": { "version_major": 4, "version_minor": 8, "precision": "single" },
        \\  "builtin_class_sizes": [
        \\    {
        \\      "build_configuration": "float_32",
        \\      "sizes": [
        \\        { "name": "Vector2", "size": 8 },
        \\        { "name": "Vector3", "size": 12 },
        \\        { "name": "AABB", "size": 24 },
        \\        { "name": "String", "size": 8 }
        \\      ]
        \\    }
        \\  ],
        \\  "builtin_class_member_offsets": [
        \\    {
        \\      "build_configuration": "float_32",
        \\      "classes": [
        \\        {
        \\          "name": "Vector2",
        \\          "members": [
        \\            { "member": "x", "offset": 0, "meta": "float" },
        \\            { "member": "y", "offset": 4, "meta": "float" }
        \\          ]
        \\        },
        \\        {
        \\          "name": "AABB",
        \\          "members": [
        \\            { "member": "position", "offset": 0, "meta": "Vector3" },
        \\            { "member": "size", "offset": 12, "meta": "Vector3" }
        \\          ]
        \\        }
        \\      ]
        \\    }
        \\  ],
        \\  "builtin_classes": [
        \\    {
        \\      "name": "Vector2",
        \\      "methods": [
        \\        { "name": "dot", "return_type": "float", "hash": 1, "arguments": [{ "name": "p_with", "type": "Vector2" }] },
        \\        { "name": "normalized", "return_type": "Vector2", "hash": 2 },
        \\        { "name": "get_base", "return_type": "Object*", "hash": 3 },
        \\        { "name": "call", "return_type": "void", "is_vararg": true, "hash": 4, "arguments": [{ "name": "p_level", "type": "int", "default_value": "0" }] }
        \\      ]
        \\    },
        \\    { "name": "Vector3" },
        \\    {
        \\      "name": "AABB",
        \\      "members": [{ "name": "position", "type": "Vector3", "description": "Origin." }],
        \\      "constructors": [
        \\        {
        \\          "index": 0,
        \\          "arguments": [
        \\            { "name": "p_position", "type": "Vector3" },
        \\            { "name": "p_owner", "type": "Object*" }
        \\          ]
        \\        }
        \\      ],
        \\      "operators": [{ "name": "+", "right_type": "AABB", "return_type": "AABB" }]
        \\    },
        \\    { "name": "String" }
        \\  ],
        \\  "classes": [
        \\    {
        \\      "name": "Object",
        \\      "api_type": "core",
        \\      "properties": [
        \\        { "name": "name", "type": "String", "getter": "get_name", "setter": "set_name" },
        \\        { "name": "multi_type", "type": "Object,-Node" }
        \\      ],
        \\      "signals": [{ "name": "script_changed" }],
        \\      "methods": [
        \\        { "name": "_notification", "is_virtual": true, "hash": 1, "return_value": { "type": "void" } },
        \\        { "name": "get_instance_id", "hash": 2, "return_value": { "type": "int" } }
        \\      ]
        \\    },
        \\    {
        \\      "name": "Node",
        \\      "api_type": "scene",
        \\      "inherits": "Object",
        \\      "properties": [{ "name": "node_index", "type": "int" }],
        \\      "signals": [{ "name": "ready", "arguments": [{ "name": "p_id", "type": "int" }] }],
        \\      "methods": [
        \\        { "name": "_process", "is_virtual": true, "hash": 3, "arguments": [{ "name": "p_delta", "type": "float" }] },
        \\        { "name": "get_node", "hash": 4, "return_value": { "type": "Node*" } },
        \\        { "name": "call_it", "is_vararg": true, "hash": 5, "arguments": [{ "name": "p_arg", "type": "int" }] }
        \\      ]
        \\    },
        \\    { "name": "Engine", "api_type": "core", "inherits": "Object" }
        \\  ],
        \\  "native_structures": [{ "name": "Owner", "format": "Object* p_owner;float weight" }],
        \\  "singletons": [{ "name": "Engine", "type": "Engine" }],
        \\  "utility_functions": [
        \\    { "name": "sin", "return_type": "float", "category": "math", "hash": 1, "arguments": [{ "name": "p_angle", "type": "float" }] }
        \\  ],
        \\  "global_constants": [{ "name": "uint8_max", "value": 255 }],
        \\  "global_enums": [{ "name": "Error" }]
        \\}
    ;

    var arena_state = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const parsed = try Schema.parse(arena, src);
    const catalog = try builtin_catalog.collect(arena, parsed.value, .float_32);
    const resolver = try TypeResolver.init(arena, parsed.value, "f32", try builtin_catalog.names(arena, catalog));
    var types: TypePool = .init(arena);
    const shared = try lower(arena, parsed.value, .float_32, catalog, &resolver, &types.semantic);

    const seen = try arena.alloc(bool, types.semantic.len());
    @memset(seen, false);
    var collector: SemanticUseCollector = .{ .seen = seen };
    for (shared.builtins) |builtin| {
        for (builtin.members) |member| try collector.optional(member.semantic_id);
        for (builtin.methods) |method| {
            for (method.arguments) |argument| try collector.record(argument.type_use.semantic_id);
            try collector.record(method.returns.semantic_id);
        }
        for (builtin.constructors) |constructor| {
            for (constructor.arguments) |argument| try collector.record(argument.type_use.semantic_id);
        }
        for (builtin.operators) |operator| {
            try collector.record(operator.returns.semantic_id);
            if (operator.right) |right| try collector.record(right.semantic_id);
        }
    }
    for (shared.classes) |class| {
        for (class.properties) |property| try collector.optional(property.semantic_id);
        for (class.signals) |signal| {
            for (signal.arguments) |argument| try collector.record(argument.semantic_id);
        }
        for (class.virtuals) |virtual| {
            for (virtual.arguments) |argument| try collector.record(argument.semantic_id);
            try collector.record(virtual.returns.semantic_id);
        }
        for (class.methods) |method| {
            for (method.arguments) |argument| try collector.record(argument.semantic_id);
            try collector.record(method.returns.semantic_id);
        }
    }
    for (shared.native_structures) |structure| {
        for (structure.members) |member| try collector.required(member.semantic_id);
    }
    for (shared.utility_functions) |function| {
        for (function.arguments) |argument| try collector.record(argument.type_use.semantic_id);
        try collector.record(function.returns.semantic_id);
    }

    for (seen) |reachable| try std.testing.expect(reachable);
    try std.testing.expect(collector.uses > types.semantic.len());

    var distinct: SemanticTypes = .init(arena);
    for (0..types.semantic.len()) |index| {
        const id: SemanticTypeId = @fromBackingInt(@intCast(index));
        _ = try distinct.intern(types.semantic.ref(id));
    }
    try std.testing.expectEqual(types.semantic.len(), distinct.len());
}

const SemanticUseCollector = struct {
    seen: []bool,
    uses: usize = 0,

    fn record(self: *SemanticUseCollector, id: SemanticTypeId) !void {
        const index: usize = @intCast(@backingInt(id));
        try std.testing.expect(index < self.seen.len);
        self.seen[index] = true;
        self.uses += 1;
    }

    fn optional(self: *SemanticUseCollector, id: ?SemanticTypeId) !void {
        if (id) |value| try self.record(value);
    }

    fn required(self: *SemanticUseCollector, id: ?SemanticTypeId) !void {
        try std.testing.expect(id != null);
        try self.record(id.?);
    }
};

const std = @import("std");
const Allocator = std.mem.Allocator;

const diagnostics = @import("../diagnostics.zig");
const Provenance = diagnostics.Provenance;
const model = @import("Api.zig");
const Schema = model.Schema;
const abi = @import("abi.zig");
const BuildConfiguration = @import("build_configuration.zig").BuildConfiguration;
const builtin_catalog = @import("builtin_catalog.zig");
const builtin_member = @import("builtin_member.zig");
const names = @import("names.zig");
const plan_verify = @import("plan_verify.zig");
const semantic_types = @import("semantic_types.zig");
const SemanticTypeId = semantic_types.SemanticTypeId;
const SemanticTypes = semantic_types.SemanticTypes;
const type_pool = @import("type_pool.zig");
const TypeId = type_pool.TypeId;
const TypePool = type_pool.TypePool;
const type_ref = @import("type_ref.zig");
const TypeRef = type_ref.TypeRef;
const type_resolver = @import("type_resolver.zig");
const TypeResolver = type_resolver.TypeResolver;
const TypePosition = type_resolver.TypePosition;
const type_rules = @import("type_rules.zig");
const model_types = @import("types.zig");
