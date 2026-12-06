pub const Severity = enum {
    warning,
    err,
};

pub const Input = enum {
    extension_api_json,

    gdextension_interface_json,

    generator,

    unknown,
};

pub const DeclarationKind = enum {
    header,
    builtin,
    builtin_member,
    builtin_method,
    builtin_constructor,
    builtin_operator,
    class,
    class_property,
    class_signal,
    class_virtual,
    class_method,
    class_enum,
    global_constant,
    global_enum,
    native_structure,
    native_member,
    singleton,
    utility_function,
    type_use,
    plan,
    unknown,
};

pub const Provenance = struct {
    input: Input = .unknown,

    path: ?[]const u8 = null,

    schema_path: ?[]const u8 = null,
    declaration: Declaration = .{},

    spelling: ?[]const u8 = null,

    pub const Declaration = struct {
        kind: DeclarationKind = .unknown,
        name: ?[]const u8 = null,
    };

    pub fn of(kind: DeclarationKind, name: ?[]const u8) Provenance {
        return .{
            .input = .extension_api_json,
            .declaration = .{ .kind = kind, .name = name },
        };
    }
};

pub const schema_path_capacity = 96;

pub fn schemaPathFor(
    input: Input,
    kind: DeclarationKind,
    name: ?[]const u8,
    buffer: *[schema_path_capacity]u8,
) ?[]const u8 {
    if (kind == .header) return "header";
    if (input != .extension_api_json) return null;
    const collection: []const u8 = switch (kind) {
        .builtin => "builtin_classes/",
        .class => "classes/",
        .native_structure => "native_structures/",
        .singleton => "singletons/",
        .utility_function => "utility_functions/",
        .global_constant => "global_constants/",
        .global_enum => "global_enums/",
        else => return null,
    };
    const declaration_name = name orelse return null;
    return std.fmt.bufPrint(buffer, "{s}{s}", .{ collection, declaration_name }) catch null;
}

pub const Code = enum {
    input_read_failed,
    input_parse_failed,
    header_rejected,
    type_coverage_missing,
    missing_builtin_class,
    duplicate_interface_type,
    missing_builtin_sizes,

    unresolved_type,
    unresolved_pointer_type,
    unresolved_enum_type,
    semantic_projection_mismatch,
    unresolved_builtin_member,

    unsupported_vararg,
    unsupported_vararg_default,
    unsupported_virtual_default,
    unsupported_inline_default,
    negative_enum_value,
    invalid_c_type_name,
    unsupported_packed_array,
    duplicate_packed_accessor,
    unknown_template_target,
    unknown_custom_replacement,
    duplicate_template_method,
    duplicate_custom_method,
    template_not_artifact,

    type_id_out_of_bounds,
    type_use_fact_mismatch,
    scalar_fact_mismatch,
    primitive_type_use_mismatch,
    declaration_mismatch,
    plan_coverage_mismatch,
    semantic_id_out_of_bounds,
    semantic_table_mismatch,
    empty_fact,
    index_out_of_bounds,
    fact_disagreement,
    default_order_mismatch,
    truncated,

    default_not_reconstructed,
    overlay_not_handled,
    api_builtin_missing,
    untested_api_version,
    inherited_custom_conflict,

    other,
};

pub fn codeForError(err: anyerror) Code {
    if (err == error.TypeIdOutOfBounds) return .type_id_out_of_bounds;
    if (err == error.TypeUseFactMismatch) return .type_use_fact_mismatch;
    if (err == error.ScalarFactMismatch) return .scalar_fact_mismatch;
    if (err == error.PrimitiveTypeUseMismatch) return .primitive_type_use_mismatch;
    if (err == error.DeclarationMismatch) return .declaration_mismatch;
    if (err == error.PlanCoverageMismatch) return .plan_coverage_mismatch;
    if (err == error.SemanticIdOutOfBounds) return .semantic_id_out_of_bounds;
    if (err == error.SemanticTableMismatch) return .semantic_table_mismatch;
    if (err == error.EmptyFact) return .empty_fact;
    if (err == error.IndexOutOfBounds) return .index_out_of_bounds;
    if (err == error.FactDisagreement) return .fact_disagreement;
    if (err == error.DefaultOrderMismatch) return .default_order_mismatch;
    if (err == error.UnsupportedVarargDefault) return .unsupported_vararg_default;
    if (err == error.UnsupportedVirtualDefault) return .unsupported_virtual_default;
    if (err == error.InputReadFailed) return .input_read_failed;
    if (err == error.InputParseFailed) return .input_parse_failed;
    if (err == error.HeaderRejected) return .header_rejected;
    if (err == error.UnresolvedType) return .unresolved_type;
    if (err == error.UnresolvedPointerType) return .unresolved_pointer_type;
    if (err == error.UnresolvedEnumType) return .unresolved_enum_type;
    if (err == error.SemanticProjectionMismatch) return .semantic_projection_mismatch;
    if (err == error.UnresolvedBuiltinMember) return .unresolved_builtin_member;
    return .other;
}

pub const Diagnostic = struct {
    code: Code,
    severity: Severity = .err,
    provenance: Provenance = .{},

    subject: ?[]const u8 = null,

    check: ?[]const u8 = null,

    detail: ?[]const u8 = null,

    err_name: ?[]const u8 = null,
};

pub fn format(d: Diagnostic, writer: *std.Io.Writer) !void {
    if (d.detail) |detail| {
        try writer.writeAll(detail);
    } else if (d.subject != null and d.check != null) {
        try writer.print("structural verification failed: {s}: {s}", .{ d.subject.?, d.check.? });
    } else if (d.subject) |subject| {
        try writer.print("structural verification failed: {s}", .{subject});
    } else {
        try writer.writeAll("generator diagnostic");
    }

    try writer.print(" [code: {s}", .{@tagName(d.code)});
    if (d.severity == .warning) try writer.writeAll(", warning");
    if (d.provenance.input != .unknown) {
        try writer.print(", input: {s}", .{@tagName(d.provenance.input)});
    }
    if (d.provenance.path) |path| try writer.print(", file: {s}", .{path});
    var derived_path: [schema_path_capacity]u8 = undefined;
    const schema_path = d.provenance.schema_path orelse schemaPathFor(
        d.provenance.input,
        d.provenance.declaration.kind,
        d.provenance.declaration.name,
        &derived_path,
    );
    if (schema_path) |path| try writer.print(", path: {s}", .{path});
    if (d.provenance.declaration.kind != .unknown) {
        try writer.print(", {s}", .{@tagName(d.provenance.declaration.kind)});
    }
    if (d.provenance.declaration.name) |name| {
        try writer.print(" `{s}`", .{name});
    }
    if (d.provenance.spelling) |spelling| {
        try writer.print(", spelling: `{s}`", .{spelling});
    }
    if (d.err_name) |err_name| try writer.print(", error: {s}", .{err_name});
    try writer.writeAll("]");
}

pub const Sink = struct {
    pub const capacity = 64;
    items: [capacity]Diagnostic = undefined,
    count: usize = 0,

    pub fn push(self: *Sink, d: Diagnostic) void {
        if (self.count == Sink.capacity) return;
        self.items[self.count] = d;
        self.count += 1;
    }

    pub fn slice(self: *const Sink) []const Diagnostic {
        return self.items[0..self.count];
    }
};

var active_sink: ?*Sink = null;

pub fn captureInto(sink: ?*Sink) void {
    active_sink = sink;
}

pub const detail_capacity = 320;

var active_bundle: ?*Collector = null;

pub fn beginBundle(bundle: *Collector) void {
    active_bundle = bundle;
}

pub fn endBundle() void {
    active_bundle = null;
}

pub fn note(comptime fmt: []const u8, args: anytype) void {
    if (active_bundle) |bundle| {
        bundle.note(fmt, args);
        return;
    }
    if (builtin.is_test) return;
    std.log.err(fmt, args);
}

pub fn reportWith(
    code: Code,
    provenance: Provenance,
    severity: Severity,
    comptime fmt: []const u8,
    args: anytype,
) void {
    var buffer: [detail_capacity]u8 = undefined;
    const detail = std.fmt.bufPrint(&buffer, fmt, args) catch fmt;
    const diagnostic: Diagnostic = .{
        .code = code,
        .severity = severity,
        .detail = detail,
        .provenance = provenance,
    };
    if (active_bundle) |bundle| {
        bundle.add(diagnostic);
        return;
    }
    emit(diagnostic);
}

pub fn warn(code: Code, provenance: Provenance, comptime fmt: []const u8, args: anytype) void {
    reportWith(code, provenance, .warning, fmt, args);
}

pub fn emit(d: Diagnostic) void {
    if (active_sink) |sink| {
        sink.push(d);
        return;
    }
    if (builtin.is_test) return;
    var buffer: [512]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    format(d, &writer) catch {
        std.log.err("{s}", .{@tagName(d.code)});
        return;
    };
    if (d.severity == .warning) {
        std.log.warn("{s}", .{writer.buffered()});
    } else {
        std.log.err("{s}", .{writer.buffered()});
    }
}

pub const Collector = struct {
    pub const capacity = 32;

    pub const Failure = Diagnostic;

    failures: [capacity]Failure = undefined,
    count: usize = 0,
    truncated: bool = false,
    first: ?anyerror = null,

    declaration: Provenance.Declaration = .{},
    input: Input = .extension_api_json,
    path: ?[]const u8 = null,

    detail_text: [capacity][detail_capacity]u8 = undefined,

    path_text: [capacity][schema_path_capacity]u8 = undefined,

    pending: ?usize = null,

    pub fn beginDeclaration(self: *Collector, kind: DeclarationKind, name: ?[]const u8) void {
        self.declaration = .{ .kind = kind, .name = name };
    }

    pub fn beginInput(self: *Collector, input: Input, path: ?[]const u8) void {
        self.input = input;
        self.path = path;
    }

    pub fn note(self: *Collector, comptime fmt: []const u8, args: anytype) void {
        if (self.pending != null) return;
        if (self.count == capacity) {
            self.truncated = true;
            return;
        }
        const slot = &self.detail_text[self.count];
        const text = std.fmt.bufPrint(slot, fmt, args) catch blk: {
            @memset(slot, 0);
            break :blk "diagnostic detail exceeded the bounded buffer";
        };
        self.failures[self.count] = .{
            .code = .other,
            .detail = text,
            .provenance = .{
                .input = self.input,
                .path = self.path,
                .declaration = self.declaration,
                .schema_path = schemaPathFor(
                    self.input,
                    self.declaration.kind,
                    self.declaration.name,
                    &self.path_text[self.count],
                ),
            },
        };
        self.pending = self.count;
        self.count += 1;
    }

    pub fn check(
        self: *Collector,
        subject: []const u8,
        check_name: []const u8,
        result: anyerror!void,
    ) void {
        result catch |err| {
            if (self.first == null) self.first = err;
            if (self.pending) |index| {
                self.pending = null;
                self.failures[index].code = codeForError(err);
                self.failures[index].err_name = @errorName(err);
                self.failures[index].subject = subject;
                self.failures[index].check = check_name;
                if (schemaPathFor(
                    self.failures[index].provenance.input,
                    self.failures[index].provenance.declaration.kind,
                    self.failures[index].provenance.declaration.name,
                    &self.path_text[index],
                )) |path| self.failures[index].provenance.schema_path = path;
                return;
            }
            self.add(.{
                .code = codeForError(err),
                .err_name = @errorName(err),
                .subject = subject,
                .check = check_name,
                .provenance = .{
                    .input = self.input,
                    .path = self.path,
                    .declaration = self.declaration,
                },
            });
        };

        self.pending = null;
    }

    pub fn add(self: *Collector, d: Diagnostic) void {
        if (self.count == capacity) {
            self.truncated = true;
            return;
        }
        var stored = d;
        stored.provenance.schema_path = self.pathOf(self.count, stored.provenance);
        self.failures[self.count] = stored;
        self.count += 1;
    }

    fn pathOf(self: *Collector, index: usize, provenance: Provenance) ?[]const u8 {
        return provenance.schema_path orelse schemaPathFor(
            provenance.input,
            provenance.declaration.kind,
            provenance.declaration.name,
            &self.path_text[index],
        );
    }

    pub fn empty(self: *const Collector) bool {
        return self.count == 0;
    }

    pub fn finish(self: *Collector) anyerror!void {
        if (self.count == 0) {
            self.pending = null;
            return;
        }

        var first = self.first;
        if (first == null) {
            for (self.failures[0..self.count]) |failure| {
                if (failure.severity == .err) {
                    first = error.ReportedFailure;
                    break;
                }
            }
        }
        std.mem.sort(Diagnostic, self.failures[0..self.count], {}, lessThanDiagnostic);
        for (self.failures[0..self.count]) |failure| emit(failure);
        if (self.truncated) {
            emit(.{
                .code = .truncated,
                .detail = "structural verification failed: further failures suppressed",
                .provenance = .{ .input = self.input, .path = self.path, .declaration = self.declaration },
            });
            if (first == null) first = error.ReportedFailure;
        }
        self.count = 0;
        self.pending = null;
        self.truncated = false;
        if (first) |err| return err;
    }
};

fn lessThanDiagnostic(_: void, a: Diagnostic, b: Diagnostic) bool {
    if (@backingInt(a.provenance.input) != @backingInt(b.provenance.input)) {
        return @backingInt(a.provenance.input) < @backingInt(b.provenance.input);
    }
    if (orderOptional(a.provenance.path, b.provenance.path) != .eq) {
        return orderOptional(a.provenance.path, b.provenance.path) == .lt;
    }
    if (orderOptional(a.provenance.schema_path, b.provenance.schema_path) != .eq) {
        return orderOptional(a.provenance.schema_path, b.provenance.schema_path) == .lt;
    }
    if (@backingInt(a.provenance.declaration.kind) != @backingInt(b.provenance.declaration.kind)) {
        return @backingInt(a.provenance.declaration.kind) < @backingInt(b.provenance.declaration.kind);
    }
    if (orderOptional(a.provenance.declaration.name, b.provenance.declaration.name) != .eq) {
        return orderOptional(a.provenance.declaration.name, b.provenance.declaration.name) == .lt;
    }
    if (orderOptional(a.subject, b.subject) != .eq) {
        return orderOptional(a.subject, b.subject) == .lt;
    }
    if (orderOptional(a.check, b.check) != .eq) {
        return orderOptional(a.check, b.check) == .lt;
    }
    if (@backingInt(a.code) != @backingInt(b.code)) return @backingInt(a.code) < @backingInt(b.code);
    if (@backingInt(a.severity) != @backingInt(b.severity)) {
        return @backingInt(a.severity) < @backingInt(b.severity);
    }
    if (orderOptional(a.err_name, b.err_name) != .eq) {
        return orderOptional(a.err_name, b.err_name) == .lt;
    }
    return orderOptional(a.detail, b.detail) == .lt;
}

fn orderOptional(a: ?[]const u8, b: ?[]const u8) std.math.Order {
    const left = a orelse "";
    const right = b orelse "";
    return std.mem.order(u8, left, right);
}

fn testEmit(collector: *Collector, sink: *Sink) ![]const Diagnostic {
    captureInto(sink);
    defer captureInto(null);
    _ = collector.finish() catch {};
    return sink.slice();
}

test "collector reports independent failures in content order" {
    var collector: Collector = .{};

    collector.beginDeclaration(.class, "Zebra");
    collector.check("Zebra", "class shell", error.FactDisagreement);
    collector.beginDeclaration(.builtin, "Vector2");
    collector.check("Vector2", "type pool", error.TypeIdOutOfBounds);
    collector.beginDeclaration(.class, "Alpha");
    collector.check("Alpha", "class shell", error.EmptyFact);

    var sink: Sink = .{};
    const items = try testEmit(&collector, &sink);
    try testing.expectEqual(@as(usize, 3), items.len);
    try testing.expectEqualStrings("Vector2", items[0].subject.?);
    try testing.expectEqual(.type_id_out_of_bounds, items[0].code);
    try testing.expectEqualStrings("Alpha", items[1].subject.?);
    try testing.expectEqualStrings("Zebra", items[2].subject.?);
    try testing.expectEqual(DeclarationKind.class, items[1].provenance.declaration.kind);
    try testing.expectEqual(Input.extension_api_json, items[1].provenance.input);
}

test "collector bounds failures and reports truncation" {
    var collector: Collector = .{};
    var index: usize = 0;
    while (index <= Collector.capacity) : (index += 1) {
        collector.check("decl", "invariant", error.EmptyFact);
    }

    var sink: Sink = .{};
    const items = try testEmit(&collector, &sink);
    try testing.expectEqual(Collector.capacity + 1, items.len);
    try testing.expectEqual(.truncated, items[Collector.capacity].code);
    try testing.expectEqual(error.EmptyFact, collector.first.?);
}

test "report merges into the classified check diagnostic" {
    var collector: Collector = .{};
    beginBundle(&collector);
    defer endBundle();
    collector.beginDeclaration(.class, "Timer");
    note("class Timer: inherits `A` but the first ancestor is `B`", .{});
    collector.check("Timer", "class shell", error.FactDisagreement);

    var sink: Sink = .{};
    const items = try testEmit(&collector, &sink);

    try testing.expectEqual(@as(usize, 1), items.len);
    try testing.expectEqual(.fact_disagreement, items[0].code);
    try testing.expect(items[0].detail != null);
    try testing.expectEqualStrings("Timer", items[0].subject.?);
    try testing.expectEqual(DeclarationKind.class, items[0].provenance.declaration.kind);

    var fail_fast: Collector = .{};
    beginBundle(&fail_fast);
    note("class Timer: import `Nope` is not a declared class", .{});
    var second_sink: Sink = .{};
    captureInto(&second_sink);
    defer captureInto(null);
    try testing.expectError(error.ReportedFailure, fail_fast.finish());
    try testing.expectEqual(@as(usize, 1), second_sink.count);
}

test "diagnostic format carries code, provenance and logical declaration" {
    var buffer: [512]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try format(.{
        .code = .unresolved_type,
        .detail = "Unresolved type: Foo*",
        .provenance = .{
            .input = .extension_api_json,
            .path = "extension_api.json",
            .declaration = .{ .kind = .class, .name = "Timer" },
            .spelling = "Foo*",
        },
    }, &writer);
    const text = writer.buffered();
    try testing.expect(std.mem.indexOf(u8, text, "[code: unresolved_type") != null);
    try testing.expect(std.mem.indexOf(u8, text, "class `Timer`") != null);
    try testing.expect(std.mem.indexOf(u8, text, "spelling: `Foo*`") != null);
    try testing.expect(std.mem.indexOf(u8, text, "file: extension_api.json") != null);
}

test "bundle order is independent of insertion order" {
    var forward: Collector = .{};
    forward.beginDeclaration(.builtin, "Vector2");
    forward.check("Vector2", "type pool", error.TypeIdOutOfBounds);
    forward.beginDeclaration(.class, "Zebra");
    forward.check("Zebra", "class shell", error.FactDisagreement);
    forward.beginDeclaration(.class, "Alpha");
    forward.check("Alpha", "class shell", error.EmptyFact);

    var backward: Collector = .{};
    backward.beginDeclaration(.class, "Alpha");
    backward.check("Alpha", "class shell", error.EmptyFact);
    backward.beginDeclaration(.class, "Zebra");
    backward.check("Zebra", "class shell", error.FactDisagreement);
    backward.beginDeclaration(.builtin, "Vector2");
    backward.check("Vector2", "type pool", error.TypeIdOutOfBounds);

    var forward_sink: Sink = .{};
    var backward_sink: Sink = .{};
    const forward_items = try testEmit(&forward, &forward_sink);
    const backward_items = try testEmit(&backward, &backward_sink);
    try testing.expectEqual(forward_items.len, backward_items.len);
    for (forward_items, backward_items) |a, b| {
        try testing.expectEqual(a.code, b.code);
        try testing.expectEqual(a.provenance.declaration.kind, b.provenance.declaration.kind);
        try testing.expectEqualStrings(a.provenance.declaration.name.?, b.provenance.declaration.name.?);
        try testing.expectEqualStrings(a.provenance.schema_path.?, b.provenance.schema_path.?);
        try testing.expectEqualStrings(a.subject.?, b.subject.?);
    }
}

test "warnings join the bundle, sort with errors, and stay non-fatal" {
    var collector: Collector = .{};
    beginBundle(&collector);
    defer endBundle();
    warn(
        .default_not_reconstructed,
        .of(.class, "Zebra"),
        "class Zebra: could not reconstruct default",
        .{},
    );
    reportWith(.unresolved_type, .of(.class, "Beta"), .err, "Unresolved type: `Foo`", .{});
    warn(
        .api_builtin_missing,
        .of(.builtin, "Vector2"),
        "Packed array builtin `Vector2` is absent from the API",
        .{},
    );

    var sink: Sink = .{};
    captureInto(&sink);
    defer captureInto(null);
    try testing.expectError(error.ReportedFailure, collector.finish());
    try testing.expectEqual(@as(usize, 3), sink.count);

    try testing.expectEqualStrings("builtin_classes/Vector2", sink.items[0].provenance.schema_path.?);
    try testing.expectEqual(Severity.warning, sink.items[0].severity);
    try testing.expectEqualStrings("classes/Beta", sink.items[1].provenance.schema_path.?);
    try testing.expectEqual(Severity.err, sink.items[1].severity);
    try testing.expectEqualStrings("classes/Zebra", sink.items[2].provenance.schema_path.?);
    try testing.expectEqual(Severity.warning, sink.items[2].severity);

    var warnings_only: Collector = .{};
    beginBundle(&warnings_only);
    warn(.untested_api_version, .{ .input = .extension_api_json, .declaration = .{ .kind = .header } }, "untested header", .{});
    var second_sink: Sink = .{};
    captureInto(&second_sink);
    try warnings_only.finish();
    try testing.expectEqual(@as(usize, 1), second_sink.count);
    try testing.expectEqualStrings("header", second_sink.items[0].provenance.schema_path.?);
}

test "collector derives logical schema paths from declaration provenance" {
    var collector: Collector = .{};
    collector.beginDeclaration(.class, "Timer");
    collector.check("Timer", "class shell", error.FactDisagreement);
    collector.beginDeclaration(.builtin, "Vector2");
    collector.check("Vector2", "type pool", error.TypeIdOutOfBounds);
    collector.beginDeclaration(.native_structure, "GDExtensionTest");
    collector.check("GDExtensionTest", "native structure", error.EmptyFact);
    collector.beginDeclaration(.header, null);
    collector.check("header", "header version", error.HeaderRejected);

    var sink: Sink = .{};
    const items = try testEmit(&collector, &sink);
    try testing.expectEqual(@as(usize, 4), items.len);

    try testing.expectEqualStrings("builtin_classes/Vector2", items[0].provenance.schema_path.?);
    try testing.expectEqualStrings("classes/Timer", items[1].provenance.schema_path.?);
    try testing.expectEqualStrings("header", items[2].provenance.schema_path.?);
    try testing.expectEqualStrings("native_structures/GDExtensionTest", items[3].provenance.schema_path.?);
}

test "format derives a logical path when the producer named only the declaration" {
    var buffer: [512]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);
    try format(.{
        .code = .default_not_reconstructed,
        .severity = .warning,
        .detail = "class Timer.start(): could not reconstruct default",
        .provenance = .of(.class, "Timer"),
    }, &writer);
    try testing.expect(std.mem.indexOf(u8, writer.buffered(), ", path: classes/Timer") != null);
}

const std = @import("std");
const builtin = @import("builtin");
const testing = std.testing;
