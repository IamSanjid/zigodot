export fn ${NameIdent}_init(
    get_proc_address: gdi.InterfaceGetProcAddress,
    library: gdi.ClassLibraryPtr,
    initialization: *gdi.Initialization,
) callconv(.c) bool {
    if (!godot.init(godot.engine_allocator, get_proc_address, library, initialization)) return false;

    var godot_version: gdi.GodotVersion2 = .{};
    godot.dispatch(.get_godot_version2, .{&godot_version});
    if (godot_version.major != 4 or
        godot_version.minor < 7)
    {
        std.log.err("Godot 4.7 or newer is required (found {d}.{d}.{d}).", .{
            godot_version.major, godot_version.minor, godot_version.patch,
        });
        return false;
    }

    return true;
}

const std = @import("std");

const godot = @import("godot");
const gdi = godot.bindings.interface;
