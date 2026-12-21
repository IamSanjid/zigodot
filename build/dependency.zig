//! Resolution of this package's assets for build helpers called from another
//! package through the optional `dependency` field.

/// The `zlob` module: from `dependency` when given, else this build's own
/// `zlob` dependency.
pub fn zlob(b: *std.Build, dependency: ?*std.Build.Dependency) *std.Build.Module {
    if (dependency) |dep| return dep.module("zlob");
    if (!b.package.isRoot() or !has(b, "zlob")) @panic(
        "pass .dependency = <zigodot dependency> when calling a build helper from another package",
    );
    return b.dependency("zlob", .{
        .target = b.graph.host,
        .optimize = .fast,
        .@"static-only" = true,
    }).module("zlob");
}

/// The file at `sub_path`: from `dependency` when given, else this build's
/// root.
pub fn file(
    b: *std.Build,
    dependency: ?*std.Build.Dependency,
    sub_path: []const u8,
) std.Build.LazyPath {
    return if (dependency) |dep| dep.path(sub_path) else b.path(sub_path);
}

fn has(b: *std.Build, name: []const u8) bool {
    for (b.package.available_deps) |dep| {
        if (std.mem.eql(u8, dep[0], name)) return true;
    }
    return false;
}

const std = @import("std");
